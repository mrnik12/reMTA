#import "RMTransitMap.h"
#import "RMRouteBulletsView.h"
#import <CoreGraphics/CoreGraphics.h>
#import <dispatch/dispatch.h>
#include <string.h>

enum { RMMaxColors = 16, RMMaxLines = 32 };

typedef struct {
    int32_t longitude1, latitude1, longitude2, latitude2;
    uint32_t routes;
} RMPackedSegment;

typedef struct {
    MKMapPoint first, last;
    uint32_t routes;
    uint16_t colors;
} RMTransitSegment;

typedef struct {
    CGFloat red, green, blue;
    uint32_t routes;
} RMTransitColor;

static NSArray *RMLines;
static NSData *RMOverviewSegments;
static NSData *RMDetailSegments;
static MKMapRect RMNetworkBounds;
static MKMapRect RMLineBounds[RMMaxLines];
static RMTransitColor RMPalette[RMMaxColors];
static NSUInteger RMColorCount;

@interface RMTransitLine ()
@property (nonatomic, copy, readwrite) NSString *routeID;
@property (nonatomic, copy, readwrite) NSString *name;
@property (nonatomic, copy, readwrite) NSString *bullet;
@property (nonatomic, copy, readwrite) NSSet *stationIDs;
@property (nonatomic) uint32_t mask;
@property (nonatomic, readwrite) NSUInteger colorIndex;
@end

@implementation RMTransitLine
@end

static NSData *RMProjectSegments(NSData *source, BOOL indexBounds)
{
    if (source.length % sizeof(RMPackedSegment) != 0) {
        return nil;
    }
    NSUInteger count = source.length / sizeof(RMPackedSegment);
    NSMutableData *result = [NSMutableData dataWithLength:count * sizeof(RMTransitSegment)];
    const uint8_t *bytes = source.bytes;
    RMTransitSegment *segments = result.mutableBytes;
    const double scale = 20000.0;
    for (NSUInteger index = 0; index < count; index++) {
        RMPackedSegment packed;
        memcpy(&packed, bytes + index * sizeof(packed), sizeof(packed));
        RMTransitSegment *segment = &segments[index];
        segment->first = MKMapPointForCoordinate((CLLocationCoordinate2D){packed.latitude1 / scale, packed.longitude1 / scale});
        segment->last = MKMapPointForCoordinate((CLLocationCoordinate2D){packed.latitude2 / scale, packed.longitude2 / scale});
        segment->routes = packed.routes;
        for (NSUInteger color = 0; color < RMColorCount; color++) {
            if (packed.routes & RMPalette[color].routes) {
                segment->colors |= 1u << color;
            }
        }
        if (indexBounds) {
            MKMapPoint first = segment->first, last = segment->last;
            MKMapRect bounds = MKMapRectMake(MIN(first.x, last.x), MIN(first.y, last.y),
                                            MAX(1.0, fabs(first.x - last.x)), MAX(1.0, fabs(first.y - last.y)));
            RMNetworkBounds = MKMapRectUnion(RMNetworkBounds, bounds);
            uint32_t routes = packed.routes;
            while (routes) {
                unsigned bit = (unsigned)__builtin_ctz(routes);
                RMLineBounds[bit] = MKMapRectUnion(RMLineBounds[bit], bounds);
                routes &= routes - 1;
            }
        }
    }
    return result;
}

static void RMLoadTransitMap(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [[NSBundle mainBundle] pathForResource:@"MTATransitMap" ofType:@"plist"];
        NSDictionary *data = path ? [NSDictionary dictionaryWithContentsOfFile:path] : nil;
        NSMutableArray *lines = [NSMutableArray array];
        NSMutableDictionary *colors = [NSMutableDictionary dictionary];
        RMNetworkBounds = MKMapRectNull;
        for (NSUInteger bit = 0; bit < RMMaxLines; bit++) {
            RMLineBounds[bit] = MKMapRectNull;
        }
        for (NSDictionary *record in [data objectForKey:@"lines"]) {
            NSString *hex = [record objectForKey:@"color"];
            NSNumber *colorIndex = [colors objectForKey:hex];
            if (!colorIndex) {
                if (RMColorCount == RMMaxColors) {
                    continue;
                }
                colorIndex = @(RMColorCount++);
                [colors setObject:colorIndex forKey:hex];
                unsigned rgb = 0;
                [[NSScanner scannerWithString:hex] scanHexInt:&rgb];
                RMPalette[colorIndex.unsignedIntegerValue] = (RMTransitColor){
                    ((rgb >> 16) & 255) / 255.0, ((rgb >> 8) & 255) / 255.0, (rgb & 255) / 255.0, 0
                };
            }
            RMTransitLine *line = [[RMTransitLine alloc] init];
            line.routeID = [record objectForKey:@"id"];
            line.name = [record objectForKey:@"name"];
            line.bullet = [record objectForKey:@"bullet"];
            line.stationIDs = [NSSet setWithArray:[record objectForKey:@"stations"]];
            line.mask = [[record objectForKey:@"mask"] unsignedIntValue];
            line.colorIndex = colorIndex.unsignedIntegerValue;
            RMPalette[line.colorIndex].routes |= line.mask;
            [lines addObject:line];
        }
        NSMutableDictionary *localLines = [NSMutableDictionary dictionary];
        for (RMTransitLine *line in lines) {
            if ([RMSubwayBaseLine(line.routeID) isEqual:line.routeID]) {
                [localLines setObject:line forKey:line.routeID];
            }
        }
        NSMutableArray *visibleLines = [NSMutableArray array];
        for (RMTransitLine *line in lines) {
            NSString *base = RMSubwayBaseLine(line.routeID);
            RMTransitLine *local = [localLines objectForKey:base];
            if (local && local != line) {
                local.mask |= line.mask;
                local.stationIDs = [local.stationIDs setByAddingObjectsFromSet:line.stationIDs];
            } else {
                [visibleLines addObject:line];
            }
        }
        RMLines = [visibleLines copy];
        RMOverviewSegments = RMProjectSegments([data objectForKey:@"overview"], NO);
        RMDetailSegments = RMProjectSegments([data objectForKey:@"detail"], YES);
    });
}

NSArray *RMTransitLines(void)
{
    RMLoadTransitMap();
    return RMLines;
}

MKMapRect RMTransitMapBounds(RMTransitLine *line)
{
    RMLoadTransitMap();
    if (!line.mask) {
        return RMNetworkBounds;
    }
    MKMapRect bounds = MKMapRectNull;
    for (uint32_t mask = line.mask; mask; mask &= mask - 1) {
        bounds = MKMapRectUnion(bounds, RMLineBounds[__builtin_ctz(mask)]);
    }
    return bounds;
}

MKMapPoint RMTransitMeshOrigin(void)
{
    return MKMapPointMake(79000000.0, 100900000.0);
}

CGFloat RMTransitLaneSpacing(double scale)
{
    CGFloat progress = MAX(0.0, MIN(1.0, (scale - 0.002) / 0.012));
    return 2.35 + 1.65 * progress;
}

CGFloat RMTransitStrokeWidth(double scale)
{
    return 0.44 + 0.54 * RMTransitLaneSpacing(scale);
}

NSData *RMBuildTransitMesh(RMTransitLine *line, BOOL detailed)
{
    RMLoadTransitMap();
    NSData *data = detailed ? RMDetailSegments : RMOverviewSegments;
    const RMTransitSegment *segments = data.bytes;
    NSUInteger count = data.length / sizeof(*segments);
    NSMutableData *mesh = [NSMutableData dataWithCapacity:count * 6 * sizeof(RMTransitVertex)];
    uint32_t selection = line.mask;
    MKMapPoint origin = RMTransitMeshOrigin();
    // Two triangles for each stroke, extruded in screen points by the vertex shader.
    static const int corners[6][2] = {{-1,-1}, {1,-1}, {-1,1}, {-1,1}, {1,-1}, {1,1}};
    for (NSUInteger index = 0; index < count; index++) {
        RMTransitSegment segment = segments[index];
        if (selection && !(segment.routes & selection)) {
            continue;
        }
        float dx = segment.last.x - segment.first.x;
        float dy = segment.last.y - segment.first.y;
        float length = sqrtf(dx * dx + dy * dy);
        if (length <= 0.0f) {
            continue;
        }
        uint16_t colors = selection ? (1u << line.colorIndex) : segment.colors;
        float offset = -((float)__builtin_popcount(colors) - 1.0f) * 0.5f;
        while (colors) {
            RMTransitColor color = RMPalette[__builtin_ctz(colors)];
            RMTransitVertex stroke[6];
            for (NSUInteger vertex = 0; vertex < 6; vertex++) {
                int end = corners[vertex][0];
                MKMapPoint endpoint = end < 0 ? segment.first : segment.last;
                stroke[vertex] = (RMTransitVertex){
                    {endpoint.x - origin.x, endpoint.y - origin.y},
                    {dx / length, dy / length},
                    {end, corners[vertex][1], offset, length},
                    {lroundf(color.red * 255), lroundf(color.green * 255), lroundf(color.blue * 255), 255}
                };
            }
            [mesh appendBytes:stroke length:sizeof(stroke)];
            colors &= colors - 1;
            offset += 1.0f;
        }
    }
    return mesh;
}

void RMDrawTransitShoreline(MKMapRect viewport, double zoomScale, CGContextRef context)
{
    static CGPathRef land;
    static MKMapPoint origin;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        origin = MKMapPointForCoordinate(CLLocationCoordinate2DMake(40.7, -74.0));
        CGMutablePathRef path = CGPathCreateMutable();
        NSString *file = [[NSBundle mainBundle] pathForResource:@"TransitShoreline" ofType:@"plist"];
        for (NSData *group in [NSArray arrayWithContentsOfFile:file]) {
            const uint8_t *bytes = group.bytes;
            NSUInteger offset = 0;
            while (group.length - offset >= sizeof(uint32_t)) {
                uint32_t count;
                memcpy(&count, bytes + offset, sizeof(count));
                offset += sizeof(count);
                if (count < 3 || count > (group.length - offset) / (2 * sizeof(int32_t))) {
                    break;
                }
                for (uint32_t index = 0; index < count; index++) {
                    int32_t pair[2];
                    memcpy(pair, bytes + offset, sizeof(pair));
                    offset += sizeof(pair);
                    MKMapPoint point = MKMapPointForCoordinate(CLLocationCoordinate2DMake(pair[1] / 100000.0,
                                                                                         pair[0] / 100000.0));
                    if (index == 0) {
                        CGPathMoveToPoint(path, NULL, point.x - origin.x, point.y - origin.y);
                    } else {
                        CGPathAddLineToPoint(path, NULL, point.x - origin.x, point.y - origin.y);
                    }
                }
                CGPathCloseSubpath(path);
            }
        }
        land = path;
    });
    CGContextSaveGState(context);
    CGContextTranslateCTM(context, (origin.x - viewport.origin.x) * zoomScale,
                          (origin.y - viewport.origin.y) * zoomScale);
    CGContextScaleCTM(context, zoomScale, zoomScale);
    CGContextSetRGBFillColor(context, 0.962, 0.951, 0.912, 1.0);
    CGContextAddPath(context, land);
    CGContextEOFillPath(context);
    CGContextRestoreGState(context);
}

static void RMStrokeStreetCells(NSDictionary *cells, MKMapRect viewport, double scale, CGContextRef context)
{
    const double cellSize = 16384.0;
    MKMapRect visible = MKMapRectInset(viewport, -2.0 / scale, -2.0 / scale);
    NSInteger maxX = floor(MKMapRectGetMaxX(visible) / cellSize);
    NSInteger maxY = floor(MKMapRectGetMaxY(visible) / cellSize);
    CGContextBeginPath(context);
    for (NSInteger x = floor(MKMapRectGetMinX(visible) / cellSize); x <= maxX; x++) {
        for (NSInteger y = floor(MKMapRectGetMinY(visible) / cellSize); y <= maxY; y++) {
            NSData *cell = [cells objectForKey:[NSString stringWithFormat:@"%ld:%ld", (long)x, (long)y]];
            const uint8_t *bytes = cell.bytes;
            NSUInteger offset = 0;
            while (cell.length - offset >= sizeof(uint32_t)) {
                uint32_t count;
                memcpy(&count, bytes + offset, sizeof(count));
                offset += sizeof(count);
                if (count < 2 || count > (cell.length - offset) / (2 * sizeof(int32_t))) {
                    break;
                }
                for (uint32_t index = 0; index < count; index++) {
                    int32_t pair[2];
                    memcpy(pair, bytes + offset, sizeof(pair));
                    offset += sizeof(pair);
                    CGFloat px = (pair[0] - viewport.origin.x) * scale;
                    CGFloat py = (pair[1] - viewport.origin.y) * scale;
                    if (index == 0) {
                        CGContextMoveToPoint(context, px, py);
                    } else {
                        CGContextAddLineToPoint(context, px, py);
                    }
                }
            }
        }
    }
    CGContextStrokePath(context);
}

void RMDrawStreetLayer(MKMapRect viewport, double scale, BOOL buildings, CGContextRef context)
{
    static NSDictionary *layers;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [[NSBundle mainBundle] pathForResource:@"TransitStreetContext" ofType:@"plist"];
        layers = [NSDictionary dictionaryWithContentsOfFile:path];
    });
    CGContextSaveGState(context);
    CGContextSetLineCap(context, kCGLineCapRound);
    CGContextSetLineJoin(context, kCGLineJoinRound);
    CGContextSetRGBStrokeColor(context, 0.71, 0.69, 0.60, buildings ? 0.34 : 0.39);
    CGContextSetLineWidth(context, buildings ? 0.8 : (scale < 0.04 ? 0.75 : 1.0));
    RMStrokeStreetCells([layers objectForKey:(buildings ? @"buildings" : @"roads")], viewport, scale, context);
    CGContextRestoreGState(context);
}

void RMDrawStreetContext(MKMapRect viewport, double zoomScale, CGContextRef context)
{
    if (zoomScale >= 0.012) {
        RMDrawStreetLayer(viewport, zoomScale, NO, context);
    }
    if (zoomScale >= 0.038) {
        RMDrawStreetLayer(viewport, zoomScale, YES, context);
    }
}

void RMDrawTransitMap(RMTransitLine *line, MKMapRect viewport, double zoomScale, CGContextRef context)
{
    if (zoomScale <= 0.0) {
        return;
    }
    RMLoadTransitMap();
    uint32_t selection = line.mask;
    uint16_t selectedColor = selection ? (1u << line.colorIndex) : 0;
    BOOL detailed = zoomScale >= 0.010;
    NSData *data = detailed ? RMDetailSegments : RMOverviewSegments;
    const RMTransitSegment *segments = data.bytes;
    NSUInteger count = data.length / sizeof(*segments);
    CGFloat width = selection ? 3.5 : RMTransitStrokeWidth(zoomScale);
    CGFloat separation = RMTransitLaneSpacing(zoomScale);
    MKMapRect clip = MKMapRectInset(viewport, -12.0 / zoomScale, -12.0 / zoomScale);
    double minX = MKMapRectGetMinX(clip), maxX = MKMapRectGetMaxX(clip);
    double minY = MKMapRectGetMinY(clip), maxY = MKMapRectGetMaxY(clip);

    CGMutablePathRef paths[RMMaxColors] = {0};
    for (NSUInteger index = 0; index < count; index++) {
        const RMTransitSegment *segment = &segments[index];
        if ((selection && !(segment->routes & selection)) ||
            MAX(segment->first.x, segment->last.x) < minX || MIN(segment->first.x, segment->last.x) > maxX ||
            MAX(segment->first.y, segment->last.y) < minY || MIN(segment->first.y, segment->last.y) > maxY) {
            continue;
        }
        uint16_t colors = selection ? selectedColor : segment->colors;
        unsigned colorCount = (unsigned)__builtin_popcount(colors);
        CGPoint first = CGPointMake((segment->first.x - viewport.origin.x) * zoomScale,
                                    (segment->first.y - viewport.origin.y) * zoomScale);
        CGPoint last = CGPointMake((segment->last.x - viewport.origin.x) * zoomScale,
                                   (segment->last.y - viewport.origin.y) * zoomScale);
        CGFloat dx = last.x - first.x, dy = last.y - first.y;
        CGFloat normalX = 0.0, normalY = 0.0;
        if (colorCount > 1) {
            CGFloat length = sqrt(dx * dx + dy * dy);
            if (length > 0.0) {
                normalX = -dy / length;
                normalY = dx / length;
            }
        }
        CGFloat offset = -((CGFloat)colorCount - 1.0) * separation / 2.0;
        while (colors) {
            unsigned color = (unsigned)__builtin_ctz(colors);
            if (!paths[color]) {
                paths[color] = CGPathCreateMutable();
            }
            CGFloat x = normalX * offset, y = normalY * offset;
            CGPathMoveToPoint(paths[color], NULL, first.x + x, first.y + y);
            CGPathAddLineToPoint(paths[color], NULL, last.x + x, last.y + y);
            colors &= colors - 1;
            offset += separation;
        }
    }

    CGContextSaveGState(context);
    CGContextSetLineCap(context, kCGLineCapRound);
    CGContextSetRGBStrokeColor(context, 1.0, 1.0, 1.0, 0.78);
    CGContextSetLineWidth(context, width + 1.15);
    for (NSUInteger color = 0; color < RMColorCount; color++) {
        if (paths[color]) {
            CGContextAddPath(context, paths[color]);
        }
    }
    CGContextStrokePath(context);
    CGContextSetLineWidth(context, width);
    for (NSUInteger color = 0; color < RMColorCount; color++) {
        if (paths[color]) {
            RMTransitColor paint = RMPalette[color];
            CGContextSetRGBStrokeColor(context, paint.red, paint.green, paint.blue, 1.0);
            CGContextAddPath(context, paths[color]);
            CGContextStrokePath(context);
            CGPathRelease(paths[color]);
        }
    }
    CGContextRestoreGState(context);
}

