#import "RMTransitRouteView.h"
#import "RMBusRoutes.h"
#import <GLKit/GLKit.h>
#import <OpenGLES/ES2/gl.h>
#import <QuartzCore/QuartzCore.h>
#import <stddef.h>

static const GLchar *RMRouteVertexShader =
    "attribute vec2 aPoint, aDirection;"
    "attribute vec4 aShape, aColor;"
    "uniform vec2 uOrigin, uClip;"
    "uniform float uScale, uLaneSpacing;"
    "uniform mediump float uRadius;"
    "varying mediump vec3 vStroke;"
    "varying lowp vec4 vColor;"
    "void main() {"
    "  float edge = uRadius + 0.75;"
    "  float side = aShape.y * edge;"
    "  vec2 normal = vec2(-aDirection.y, aDirection.x);"
    "  vec2 p = (aPoint - uOrigin) * uScale + aDirection * (aShape.x * edge)"
    "           + normal * (side + aShape.z * uLaneSpacing);"
    "  gl_Position = vec4(p * uClip + vec2(-1.0, 1.0), 0.0, 1.0);"
    "  float span = aShape.w * uScale;"
    "  vStroke = vec3(aShape.x * edge + (aShape.x > 0.0 ? span : 0.0), side, span);"
    "  vColor = aColor;"
    "}";

static const GLchar *RMRouteFragmentShader =
    "precision mediump float;"
    "uniform mediump float uRadius;"
    "uniform lowp float uCasing;"
    "varying mediump vec3 vStroke;"
    "varying lowp vec4 vColor;"
    "void main() {"
    "  float cap = max(max(-vStroke.x, vStroke.x - vStroke.z), 0.0);"
    "  float distanceToStroke = length(vec2(cap, vStroke.y));"
    "  lowp float alpha = clamp(uRadius + 0.55 - distanceToStroke, 0.0, 1.0);"
    "  lowp vec3 color = mix(vColor.rgb, vec3(1.0), uCasing);"
    "  gl_FragColor = vec4(color * alpha, alpha);"
    "}";

static const GLchar *RMTerrainVertexShader =
    "attribute vec2 aPoint, aUV;"
    "uniform vec2 uOrigin, uClip;"
    "uniform float uScale;"
    "varying mediump vec2 vUV;"
    "void main() {"
    "  gl_Position = vec4((aPoint - uOrigin) * uScale * uClip + vec2(-1.0, 1.0), 0.0, 1.0);"
    "  vUV = aUV;"
    "}";

static const GLchar *RMTerrainFragmentShader =
    "precision mediump float;"
    "uniform lowp vec3 uPaint;"
    "uniform sampler2D uMask;"
    "uniform bool uTextured;"
    "uniform vec2 uEdge;"
    "uniform lowp float uOpacity;"
    "varying mediump vec2 vUV;"
    "void main() {"
    "  lowp float alpha = 1.0;"
    "  if (uTextured) {"
    "    vec2 edge = min(vUV, vec2(1.0) - vUV) * uEdge;"
    "    alpha = texture2D(uMask, vUV).a * uOpacity * smoothstep(0.0, 1.0, min(edge.x, edge.y));"
    "  }"
    "  gl_FragColor = vec4(uPaint * alpha, alpha);"
    "}";

static GLuint RMCompileShader(GLenum type, const GLchar *source)
{
    GLuint shader = glCreateShader(type);
    glShaderSource(shader, 1, &source, NULL);
    glCompileShader(shader);
    GLint compiled = GL_FALSE;
    glGetShaderiv(shader, GL_COMPILE_STATUS, &compiled);
    if (!compiled) {
        glDeleteShader(shader);
        return 0;
    }
    return shader;
}

static GLuint RMCreateMapProgram(BOOL routes)
{
    GLuint vertex = RMCompileShader(GL_VERTEX_SHADER, routes ? RMRouteVertexShader : RMTerrainVertexShader);
    GLuint fragment = RMCompileShader(GL_FRAGMENT_SHADER, routes ? RMRouteFragmentShader : RMTerrainFragmentShader);
    GLuint program = 0;
    if (vertex && fragment) {
        program = glCreateProgram();
        glAttachShader(program, vertex);
        glAttachShader(program, fragment);
        glBindAttribLocation(program, 0, "aPoint");
        if (routes) {
            glBindAttribLocation(program, 1, "aDirection");
            glBindAttribLocation(program, 2, "aShape");
            glBindAttribLocation(program, 3, "aColor");
        } else {
            glBindAttribLocation(program, 1, "aUV");
        }
        glLinkProgram(program);
        GLint linked = GL_FALSE;
        glGetProgramiv(program, GL_LINK_STATUS, &linked);
        if (!linked) {
            glDeleteProgram(program);
            program = 0;
        }
    }
    if (vertex) {
        glDeleteShader(vertex);
    }
    if (fragment) {
        glDeleteShader(fragment);
    }
    return program;
}

@interface RMTransitRouteView () <GLKViewDelegate>
@end

@implementation RMTransitRouteView {
    GLKView *_surface;
    GLuint _program;
    GLuint _buffers[2];
    GLuint _busBuffers[2];
    GLsizei _busOverviewCount;
    GLuint _terrainProgram, _landBuffer, _streetTextures[2];
    GLsizei _landCount;
    GLint _terrainOrigin, _terrainClip, _terrainScale, _paint, _textured, _mask, _edge, _detailOpacity;
    NSData *_streetPixels[2], *_uploadedStreetPixels[2];
    NSUInteger _streetWidths[2], _streetHeights[2];
    MKMapRect _streetRects[2];
    CGFloat _streetOpacities[2];
    BOOL _purgeStreetTexture;
    GLsizei _counts[2];
    GLint _originUniform, _clipUniform, _scaleUniform, _laneSpacingUniform, _radiusUniform, _casingUniform;
    MKMapRect _viewport;
    double _scale;
    BOOL _meshDirty;
}

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.opaque = NO;
        self.backgroundColor = [UIColor clearColor];
        self.contentMode = UIViewContentModeRedraw;
        self.userInteractionEnabled = NO;
        EAGLContext *context = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2];
        EAGLContext *previous = [EAGLContext currentContext];
        NSString *meshPath = [[NSBundle mainBundle] pathForResource:@"TransitShorelineMesh" ofType:@"bin"];
        NSData *land = meshPath ? [NSData dataWithContentsOfFile:meshPath] : nil;
        if (land.length && land.length % (6 * sizeof(GLfloat)) == 0 &&
            context && [EAGLContext setCurrentContext:context]) {
            _program = RMCreateMapProgram(YES);
            _terrainProgram = RMCreateMapProgram(NO);
            if (_program && _terrainProgram) {
                _terrainOrigin = glGetUniformLocation(_terrainProgram, "uOrigin");
                _terrainClip = glGetUniformLocation(_terrainProgram, "uClip");
                _terrainScale = glGetUniformLocation(_terrainProgram, "uScale");
                _paint = glGetUniformLocation(_terrainProgram, "uPaint");
                _textured = glGetUniformLocation(_terrainProgram, "uTextured");
                _mask = glGetUniformLocation(_terrainProgram, "uMask");
                _edge = glGetUniformLocation(_terrainProgram, "uEdge");
                _detailOpacity = glGetUniformLocation(_terrainProgram, "uOpacity");
                glGenBuffers(1, &_landBuffer);
                glBindBuffer(GL_ARRAY_BUFFER, _landBuffer);
                glBufferData(GL_ARRAY_BUFFER, land.length, land.bytes, GL_STATIC_DRAW);
                _landCount = (GLsizei)(land.length / (2 * sizeof(GLfloat)));
                _originUniform = glGetUniformLocation(_program, "uOrigin");
                _clipUniform = glGetUniformLocation(_program, "uClip");
                _scaleUniform = glGetUniformLocation(_program, "uScale");
                _laneSpacingUniform = glGetUniformLocation(_program, "uLaneSpacing");
                _radiusUniform = glGetUniformLocation(_program, "uRadius");
                _casingUniform = glGetUniformLocation(_program, "uCasing");
                glGenBuffers(2, _buffers);
                _meshDirty = YES;
                _surface = [[GLKView alloc] initWithFrame:self.bounds context:context];
                _surface.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                _surface.backgroundColor = [UIColor colorWithRed:0.962 green:0.951 blue:0.912 alpha:1.0];
                _surface.opaque = YES;
                _surface.layer.opaque = YES;
                _surface.drawableColorFormat = [UIScreen mainScreen].scale <= 1.0
                    ? GLKViewDrawableColorFormatRGB565 : GLKViewDrawableColorFormatRGBA8888;
                _surface.enableSetNeedsDisplay = YES;
                _surface.userInteractionEnabled = NO;
                _surface.delegate = self;
                [self addSubview:_surface];
            } else {
                if (_program) glDeleteProgram(_program);
                if (_terrainProgram) glDeleteProgram(_terrainProgram);
                _program = 0;
                _terrainProgram = 0;
            }
            [EAGLContext setCurrentContext:previous];
        }
    }
    return self;
}

- (void)dealloc
{
    _surface.delegate = nil;
    if (_program) {
        EAGLContext *previous = [EAGLContext currentContext];
        if ([EAGLContext setCurrentContext:_surface.context]) {
            glDeleteBuffers(2, _buffers);
            glDeleteBuffers(2, _busBuffers);
            glDeleteProgram(_program);
            glDeleteProgram(_terrainProgram);
            glDeleteBuffers(1, &_landBuffer);
            glDeleteTextures(2, _streetTextures);
            [EAGLContext setCurrentContext:previous == _surface.context ? nil : previous];
        }
    }
}

- (void)setLine:(RMTransitLine *)line
{
    if (_line != line) {
        _line = line;
        _meshDirty = YES;
        [self refresh];
    }
}

- (void)showViewport:(MKMapRect)viewport scale:(double)scale
{
    if (_scale != scale || !MKMapRectEqualToRect(_viewport, viewport)) {
        _viewport = viewport;
        _scale = scale;
        [self refresh];
    }
}

- (BOOL)usesStreetMasks
{
    return _surface != nil;
}

- (void)showStreetMask:(NSData *)pixels width:(NSUInteger)width height:(NSUInteger)height
               mapRect:(MKMapRect)mapRect buildings:(BOOL)buildings opacity:(CGFloat)opacity
{
    NSUInteger layer = buildings ? 1 : 0;
    if (_streetPixels[layer] == pixels && _streetOpacities[layer] == opacity) {
        return;
    }
    _streetPixels[layer] = pixels;
    _streetWidths[layer] = width;
    _streetHeights[layer] = height;
    _streetRects[layer] = mapRect;
    _streetOpacities[layer] = opacity;
    if (_surface) {
        [_surface setNeedsDisplay];
    }
}

- (void)purgeStreetTexture
{
    for (NSUInteger layer = 0; layer < 2; layer++) {
        _streetPixels[layer] = nil;
        _uploadedStreetPixels[layer] = nil;
        _streetOpacities[layer] = 0.0;
    }
    _purgeStreetTexture = YES;
    if (_surface && self.window) {
        [_surface setNeedsDisplay];
    }
}

- (void)refresh
{
    if (_surface) {
        [_surface setNeedsDisplay];
    } else {
        [self setNeedsDisplay];
    }
}

- (void)setBusRoute:(RMBusRoute *)busRoute
{
    if (_busRoute != busRoute) {
        _busRoute = busRoute;
        [self refresh];
    }
}

static float RMBusColorVisibility(double scale)
{
    return MAX(0.0, MIN(1.0, (scale - 0.0055) / 0.004));
}

- (void)drawBusPathsInContext:(CGContextRef)context
{
    const float *points = RMBusMapPoints().bytes;
    MKMapPoint origin = RMTransitMeshOrigin();
    float mix = RMBusColorVisibility(_scale);
    CGFloat x = origin.x - _viewport.origin.x, y = origin.y - _viewport.origin.y;
    NSArray *routes = RMBusMapRoutesInDrawOrder();
    NSUInteger count = routes.count + (self.busRoute ? 1 : 0);
    for (NSUInteger i = 0; i < count; i++) {
        BOOL highlighted = i == routes.count;
        RMBusRoute *route = highlighted ? self.busRoute : [routes objectAtIndex:i];
        RMBusMapRange range = RMBusMapRouteRange(route);
        if (!range.count || !MKMapRectIntersectsRect(range.bounds, _viewport) ||
            (!highlighted && route == self.busRoute)) {
            continue;
        }
        float rgb[3];
        RMBusMapColor(route.mapColor, rgb);
        float colorMix = highlighted ? 1.0f : (self.busRoute ? 0.0f : mix);
        CGContextSetLineWidth(context, highlighted ? 2.35 : 1.0 + mix);
        CGContextSetRGBStrokeColor(context, 1 - colorMix + colorMix * rgb[0],
                                  1 - colorMix + colorMix * rgb[1], 1 - colorMix + colorMix * rgb[2], 1);
        CGContextBeginPath(context);
        for (NSUInteger index = range.first; index < range.first + range.count; index += 2) {
            const float *p = points + index * 2;
            CGContextMoveToPoint(context, (p[0] + x) * _scale, (p[1] + y) * _scale);
            CGContextAddLineToPoint(context, (p[2] + x) * _scale, (p[3] + y) * _scale);
        }
        CGContextStrokePath(context);
    }
}

- (void)drawRect:(CGRect)rect
{
    if (!_surface && _scale > 0.0) {
        CGContextRef context = UIGraphicsGetCurrentContext();
        CGContextSetRGBFillColor(context, 0.78, 0.867, 0.91, 1.0);
        CGContextFillRect(context, self.bounds);
        RMDrawTransitShoreline(_viewport, _scale, context);
        RMDrawStreetContext(_viewport, _scale, context);
        if (self.busMode) {
            [self drawBusPathsInContext:context];
        } else {
            RMDrawTransitMap(self.line, _viewport, _scale, context);
        }
    }
}

- (void)drawTerrainWithOrigin:(MKMapPoint)origin clipX:(GLfloat)clipX clipY:(GLfloat)clipY
{
    glDisable(GL_BLEND);
    glUseProgram(_terrainProgram);
    glUniform2f(_terrainOrigin, _viewport.origin.x - origin.x, _viewport.origin.y - origin.y);
    glUniform2f(_terrainClip, clipX, clipY);
    glUniform1f(_terrainScale, _scale);
    glUniform3f(_paint, 0.962f, 0.951f, 0.912f);
    glUniform1i(_textured, 0);
    glDisableVertexAttribArray(1);
    glDisableVertexAttribArray(2);
    glDisableVertexAttribArray(3);
    glEnableVertexAttribArray(0);
    glBindBuffer(GL_ARRAY_BUFFER, _landBuffer);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, NULL);
    glDrawArrays(GL_TRIANGLES, 0, _landCount);

    if (_purgeStreetTexture) {
        glDeleteTextures(2, _streetTextures);
        _streetTextures[0] = _streetTextures[1] = 0;
        _purgeStreetTexture = NO;
    }
    [self drawStreetTexture:0 origin:origin];
    [self drawStreetTexture:1 origin:origin];
}

- (void)drawStreetTexture:(NSUInteger)layer origin:(MKMapPoint)origin
{
    if (!_streetPixels[layer] || _streetOpacities[layer] <= 0.0) {
        return;
    }
    glActiveTexture(GL_TEXTURE0);
    if (!_streetTextures[layer]) {
        glGenTextures(1, &_streetTextures[layer]);
        glBindTexture(GL_TEXTURE_2D, _streetTextures[layer]);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    } else {
        glBindTexture(GL_TEXTURE_2D, _streetTextures[layer]);
    }
    if (_uploadedStreetPixels[layer] != _streetPixels[layer]) {
        glTexImage2D(GL_TEXTURE_2D, 0, GL_ALPHA, (GLsizei)_streetWidths[layer], (GLsizei)_streetHeights[layer],
                     0, GL_ALPHA, GL_UNSIGNED_BYTE, _streetPixels[layer].bytes);
        _uploadedStreetPixels[layer] = _streetPixels[layer];
    }

    GLfloat left = MKMapRectGetMinX(_streetRects[layer]) - origin.x;
    GLfloat right = MKMapRectGetMaxX(_streetRects[layer]) - origin.x;
    GLfloat top = MKMapRectGetMinY(_streetRects[layer]) - origin.y;
    GLfloat bottom = MKMapRectGetMaxY(_streetRects[layer]) - origin.y;
    const GLfloat quad[] = {left, top, 0, 0, right, top, 1, 0,
                            left, bottom, 0, 1, right, bottom, 1, 1};
    glEnable(GL_BLEND);
    glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
    glUniform3f(_paint, 0.71f, 0.69f, 0.60f);
    glUniform1i(_textured, 1);
    glUniform1i(_mask, 0);
    glUniform1f(_detailOpacity, _streetOpacities[layer]);
    glUniform2f(_edge, (right - left) * _scale / 16.0, (bottom - top) * _scale / 16.0);
    glBindBuffer(GL_ARRAY_BUFFER, 0);
    glEnableVertexAttribArray(1);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 4 * sizeof(GLfloat), quad);
    glVertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, 4 * sizeof(GLfloat), quad + 2);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
}

- (void)drawBusPathsOnSurface:(GLKView *)view
{
    glDisable(GL_BLEND);
    glUniform1i(_textured, 0);
    glDisableVertexAttribArray(1);
    float mix = RMBusColorVisibility(_scale);
    CGFloat density = view.contentScaleFactor;
    glLineWidth(MAX(1.0, density * (1.0 + mix * 0.65)));
    if (mix == 0.0f) {
        if (!_busBuffers[0]) {
            NSString *path = [[NSBundle mainBundle] pathForResource:@"MTABusOverview" ofType:@"bin"];
            NSData *points = path ? [NSData dataWithContentsOfFile:path] : RMBusMapPoints();
            glGenBuffers(1, &_busBuffers[0]);
            glBindBuffer(GL_ARRAY_BUFFER, _busBuffers[0]);
            glBufferData(GL_ARRAY_BUFFER, points.length, points.bytes, GL_STATIC_DRAW);
            _busOverviewCount = (GLsizei)(points.length / (2 * sizeof(float)));
        }
        glBindBuffer(GL_ARRAY_BUFFER, _busBuffers[0]);
        glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, NULL);
        glUniform3f(_paint, 1.0f, 1.0f, 1.0f);
        glDrawArrays(GL_LINES, 0, _busOverviewCount);
        if (!self.busRoute) {
            return;
        }
    }
    if (!_busBuffers[1]) {
        NSData *points = RMBusMapPoints();
        glGenBuffers(1, &_busBuffers[1]);
        glBindBuffer(GL_ARRAY_BUFFER, _busBuffers[1]);
        glBufferData(GL_ARRAY_BUFFER, points.length, points.bytes, GL_STATIC_DRAW);
    }
    glBindBuffer(GL_ARRAY_BUFFER, _busBuffers[1]);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, NULL);
    BOOL drawByRoute = _scale >= 0.012;
    if (mix > 0.0f && !drawByRoute) {
        for (NSUInteger color = 0; color < RMBusMapColorCount; color++) {
            float rgb[3];
            RMBusMapColor(color, rgb);
            if (self.busRoute) {
                glUniform3f(_paint, 0.92f, 0.92f, 0.92f);
            } else {
                glUniform3f(_paint, 1 - mix + mix * rgb[0], 1 - mix + mix * rgb[1], 1 - mix + mix * rgb[2]);
            }
            RMBusMapRange range = RMBusMapColorRange(color);
            glDrawArrays(GL_LINES, (GLint)range.first, (GLsizei)range.count);
        }
    }
    if (drawByRoute) {
        MKMapRect area = MKMapRectInset(_viewport, -4.0 / _scale, -4.0 / _scale);
        for (RMBusRoute *route in RMBusMapRoutesInDrawOrder()) {
            RMBusMapRange range = RMBusMapRouteRange(route);
            if (!MKMapRectIntersectsRect(range.bounds, area)) {
                continue;
            }
            float rgb[3];
            RMBusMapColor(route.mapColor, rgb);
            if (self.busRoute) {
                glUniform3f(_paint, 0.92f, 0.92f, 0.92f);
            } else {
                glUniform3fv(_paint, 1, rgb);
            }
            glDrawArrays(GL_LINES, (GLint)range.first, (GLsizei)range.count);
        }
    }
    if (self.busRoute) {
        RMBusMapRange range = RMBusMapRouteRange(self.busRoute);
        float rgb[3];
        RMBusMapColor(self.busRoute.mapColor, rgb);
        glUniform3fv(_paint, 1, rgb);
        glLineWidth(MAX(2.0, density * 2.35));
        glDrawArrays(GL_LINES, (GLint)range.first, (GLsizei)range.count);
    }
}

- (void)glkView:(GLKView *)view drawInRect:(CGRect)rect
{
    glClearColor(0.78f, 0.867f, 0.91f, 1.0f);
    glClear(GL_COLOR_BUFFER_BIT);
    if (_scale <= 0.0 || view.bounds.size.width <= 0 || view.bounds.size.height <= 0) {
        return;
    }
    if (_meshDirty && !self.busMode) {
        for (NSUInteger level = 0; level < 2; level++) {
            NSData *data = RMBuildTransitMesh(self.line, level != 0);
            glBindBuffer(GL_ARRAY_BUFFER, _buffers[level]);
            glBufferData(GL_ARRAY_BUFFER, data.length, data.bytes, GL_STATIC_DRAW);
            _counts[level] = (GLsizei)(data.length / sizeof(RMTransitVertex));
        }
        _meshDirty = NO;
    }
    NSUInteger level = _scale >= 0.010;
    glViewport(0, 0, (GLsizei)view.drawableWidth, (GLsizei)view.drawableHeight);
    MKMapPoint origin = RMTransitMeshOrigin();
    GLfloat clipX = 2.0 / view.bounds.size.width, clipY = -2.0 / view.bounds.size.height;
    [self drawTerrainWithOrigin:origin clipX:clipX clipY:clipY];
    if (self.busMode) {
        [self drawBusPathsOnSurface:view];
        return;
    }
    glUseProgram(_program);
    glEnable(GL_BLEND);
    glBlendFunc(GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
    glUniform2f(_originUniform, _viewport.origin.x - origin.x, _viewport.origin.y - origin.y);
    glUniform2f(_clipUniform, clipX, clipY);
    glUniform1f(_scaleUniform, _scale);
    glBindBuffer(GL_ARRAY_BUFFER, _buffers[level]);
    for (GLuint index = 0; index < 4; index++) {
        glEnableVertexAttribArray(index);
    }
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, sizeof(RMTransitVertex), (const GLvoid *)offsetof(RMTransitVertex, point));
    glVertexAttribPointer(1, 2, GL_FLOAT, GL_FALSE, sizeof(RMTransitVertex), (const GLvoid *)offsetof(RMTransitVertex, direction));
    glVertexAttribPointer(2, 4, GL_FLOAT, GL_FALSE, sizeof(RMTransitVertex), (const GLvoid *)offsetof(RMTransitVertex, shape));
    glVertexAttribPointer(3, 4, GL_UNSIGNED_BYTE, GL_TRUE, sizeof(RMTransitVertex), (const GLvoid *)offsetof(RMTransitVertex, color));
    glUniform1f(_laneSpacingUniform, RMTransitLaneSpacing(_scale));
    float radius = self.line ? 1.75f : RMTransitStrokeWidth(_scale) * 0.5f;
    glUniform1f(_casingUniform, 1.0f);
    glUniform1f(_radiusUniform, radius + 0.55f);
    glDrawArrays(GL_TRIANGLES, 0, _counts[level]);
    glUniform1f(_casingUniform, 0.0f);
    glUniform1f(_radiusUniform, radius);
    glDrawArrays(GL_TRIANGLES, 0, _counts[level]);
}

@end
