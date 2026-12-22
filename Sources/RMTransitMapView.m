#import "RMPlatformUI.h"
#import "RMTransitMapView.h"
#import "RMSubwayStation.h"
#import "RMRouteBulletsView.h"
#import "RMTransitMap.h"
#import "RMTransitRouteView.h"
#import "RMBusRoutes.h"
#import <QuartzCore/QuartzCore.h>

enum { RMMaxStationDots = 14 };
static const double RMMaximumDotSpan = 0.055;
static const double RMMaximumScale = 0.16;
static const CGFloat RMRasterMargin = 96.0;
static const CGFloat RMRasterPrefetch = 40.0;
static const CGFloat RMBusPinSpacing = 36.0;
static NSString *const RMCalloutAppearanceKey = @"stationCalloutAppearance";

static BOOL RMBusStopsShareName(MKPointAnnotation *first, MKPointAnnotation *second)
{
    return [first isKindOfClass:[RMBusMapStop class]] && [second isKindOfClass:[RMBusMapStop class]] &&
        [first.title isEqualToString:second.title];
}

static CGFloat RMStationDotOpacity(CGFloat width, double scale)
{
    if (scale <= 0.0) {
        return 0.0;
    }
    double span = width * 360.0 / (scale * MKMapSizeWorld.width);
    return MAX(0.0, MIN(1.0, (RMMaximumDotSpan - span) / 0.009));
}

typedef struct {
    MKMapPoint center;
    double scale;
} RMTransitCamera;

static MKMapRect RMViewport(RMTransitCamera camera, CGSize size)
{
    double width = size.width / camera.scale, height = size.height / camera.scale;
    return MKMapRectMake(camera.center.x - width / 2.0, camera.center.y - height / 2.0, width, height);
}

static RMTransitCamera RMFitCamera(MKMapRect area, CGSize size, UIEdgeInsets padding)
{
    double width = MAX(1.0, size.width - padding.left - padding.right);
    double height = MAX(1.0, size.height - padding.top - padding.bottom);
    double scale = MIN(width / MAX(1.0, area.size.width), height / MAX(1.0, area.size.height));
    scale = MIN(scale, RMMaximumScale);
    return (RMTransitCamera){
        MKMapPointMake(MKMapRectGetMidX(area) + (padding.right - padding.left) / (2.0 * scale),
                       MKMapRectGetMidY(area) + (padding.bottom - padding.top) / (2.0 * scale)), scale
    };
}

static MKMapPoint RMPointAtScreenPoint(RMTransitCamera camera, CGSize size, CGPoint point)
{
    return MKMapPointMake(camera.center.x + (point.x - size.width / 2.0) / camera.scale,
                          camera.center.y + (point.y - size.height / 2.0) / camera.scale);
}

static RMTransitCamera RMCameraAtAnchor(MKMapPoint anchor, CGSize size, CGPoint point, double scale)
{
    return (RMTransitCamera){
        MKMapPointMake(anchor.x - (point.x - size.width / 2.0) / scale,
                       anchor.y - (point.y - size.height / 2.0) / scale), scale
    };
}

static UIImage *RMStationDotImage(BOOL selected)
{
    static UIImage *images[2];
    NSUInteger index = selected ? 1 : 0;
    if (!images[index]) {
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(34.0, 34.0), NO, 0.0);
        [[UIColor colorWithWhite:0.17 alpha:1.0] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(11.0, 11.0, 12.0, 12.0)] fill];
        [[UIColor whiteColor] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(12.5, 12.5, 9.0, 9.0)] fill];
        if (selected) {
            [[UIColor colorWithRed:0.23 green:0.48 blue:0.76 alpha:1.0] setFill];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(14.0, 14.0, 6.0, 6.0)] fill];
        }
        images[index] = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
    }
    return images[index];
}

@interface RMMapStationLabel : UIView
@property (nonatomic, strong) MKPointAnnotation *station;
@property (nonatomic, readonly) CGFloat labelWidth;
@property (nonatomic) BOOL prefersLeft;
@end

@implementation RMMapStationLabel {
    UILabel *_name;
    RMRouteBulletsView *_bullets;
    CGFloat _labelWidth;
}

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.accessibilityElementsHidden = YES;
        _name = [[UILabel alloc] initWithFrame:CGRectZero];
        _name.backgroundColor = [UIColor clearColor];
        _name.font = [UIFont boldSystemFontOfSize:11.0];
        _name.textColor = [UIColor colorWithWhite:0.15 alpha:1.0];
        _name.shadowColor = [UIColor colorWithWhite:1.0 alpha:0.95];
        _name.shadowOffset = CGSizeMake(0.0, 1.0);
        [self addSubview:_name];
        _bullets = [[RMRouteBulletsView alloc] initWithFrame:CGRectZero];
        _bullets.preferredBulletSize = 11.0;
        [self addSubview:_bullets];
    }
    return self;
}

- (CGFloat)labelWidth
{
    return _labelWidth;
}

- (void)setStation:(MKPointAnnotation *)station
{
    if (_station != station) {
        _station = station;
        _name.text = station.title;
        _bullets.lines = [station isKindOfClass:[RMSubwayStation class]] ? [(RMSubwayStation *)station lines] : nil;
        CGFloat titleWidth = ceil([station.title sizeWithFont:_name.font].width) + 2.0;
        _labelWidth = MIN(138.0, MAX(titleWidth, 13.0 * _bullets.lines.count));
        self.prefersLeft = NO;
        [self setNeedsLayout];
    }
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    _name.frame = CGRectMake(0.0, 0.0, self.bounds.size.width, 13.0);
    _bullets.frame = CGRectMake(0.0, 13.0, self.bounds.size.width, 11.0);
}

@end

static BOOL RMLabelFits(CGRect candidate, CGRect area, CGRect occupied[],
                        NSUInteger occupiedCount, CGPoint points[], BOOL shown[],
                        NSUInteger dotCount, NSUInteger owner)
{
    if (!CGRectContainsRect(area, candidate)) {
        return NO;
    }
    for (NSUInteger index = 0; index < occupiedCount; index++) {
        if (CGRectIntersectsRect(candidate, occupied[index])) {
            return NO;
        }
    }
    for (NSUInteger index = 0; index < dotCount; index++) {
        if (index != owner && shown[index] &&
            CGRectContainsPoint(CGRectInset(candidate, -8.0, -8.0), points[index])) {
            return NO;
        }
    }
    return YES;
}

@interface RMStreetMask : NSObject
@property (nonatomic, strong) NSData *pixels;
@property (nonatomic) NSUInteger width, height;
@property (nonatomic) MKMapRect viewport;
@property (nonatomic) double scale;
@end

@implementation RMStreetMask
@end

// MapKit on iOS 6 uses this UIKit control for its station/pin callouts.
@protocol RMNativeStationCallout <NSObject>
- (void)setTitle:(NSString *)title;
- (void)setSubtitle:(NSString *)subtitle;
- (void)setRightView:(UIView *)rightView;
- (void)setMaximumWidth:(float)width;
- (void)setCanAnchorFromBottom:(BOOL)allow;
- (void)setAnchorPoint:(CGPoint)point boundaryRect:(CGRect)bounds animate:(BOOL)animated;
@end

// The iOS 5 map bubble uses a glossy black face and UIKit's blue detail button.
@interface RMClassicStationCallout : UIControl <RMNativeStationCallout>
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic, strong) UIView *rightView;
@property (nonatomic) float maximumWidth;
@property (nonatomic) BOOL canAnchorFromBottom;
@end

@implementation RMClassicStationCallout {
    UILabel *_titleLabel;
    UILabel *_subtitleLabel;
    CGFloat _tailX;
    BOOL _belowPin;
}

static const CGFloat RMClassicBubbleHeight = 48.0;
static const CGFloat RMClassicTailHeight = 9.0;

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.isAccessibilityElement = NO;
        self.contentMode = UIViewContentModeRedraw;

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _titleLabel.font = [UIFont boldSystemFontOfSize:16.0];
        _titleLabel.textColor = [UIColor whiteColor];
        _titleLabel.backgroundColor = [UIColor clearColor];
        [self addSubview:_titleLabel];

        _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        _subtitleLabel.font = [UIFont systemFontOfSize:12.0];
        _subtitleLabel.textColor = [UIColor colorWithWhite:0.87 alpha:1.0];
        _subtitleLabel.backgroundColor = [UIColor clearColor];
        [self addSubview:_subtitleLabel];
    }
    return self;
}

- (void)setRightView:(UIView *)rightView
{
    [_rightView removeFromSuperview];
    _rightView = rightView;
    if (rightView) {
        [self addSubview:rightView];
    }
}

- (void)setAnchorPoint:(CGPoint)point boundaryRect:(CGRect)bounds animate:(BOOL)animated
{
    _titleLabel.text = self.title;
    _subtitleLabel.text = self.subtitle;
    _subtitleLabel.hidden = !self.subtitle.length;
    CGFloat textWidth = MAX([self.title sizeWithFont:_titleLabel.font].width,
                            [self.subtitle sizeWithFont:_subtitleLabel.font].width);
    CGFloat buttonWidth = 44.0;
    CGFloat width = MIN(MIN(self.maximumWidth, 320.0), MAX(110.0, ceil(textWidth) + 10.0 + buttonWidth));
    CGFloat height = RMClassicBubbleHeight + RMClassicTailHeight;
    CGFloat left = MIN(CGRectGetMaxX(bounds) - width, MAX(CGRectGetMinX(bounds), point.x - width / 2.0));
    _belowPin = point.y - height < CGRectGetMinY(bounds) && self.canAnchorFromBottom;
    CGFloat top = _belowPin ? point.y : point.y - height;
    self.frame = CGRectMake(left, top, width, height);
    _tailX = MIN(width - 13.0, MAX(13.0, point.x - left));
    self.hidden = top < CGRectGetMinY(bounds) || top + height > CGRectGetMaxY(bounds);

    CGFloat bodyTop = _belowPin ? RMClassicTailHeight : 0.0;
    CGFloat available = MAX(0.0, width - buttonWidth - 10.0);
    _titleLabel.frame = CGRectMake(10.0, bodyTop + (_subtitleLabel.hidden ? 14.0 : 6.0), available, 20.0);
    _subtitleLabel.frame = CGRectMake(10.0, bodyTop + 26.0, available, 16.0);
    self.rightView.center = CGPointMake(width - buttonWidth / 2.0, bodyTop + RMClassicBubbleHeight / 2.0);
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect
{
    CGFloat bodyTop = _belowPin ? RMClassicTailHeight : 0.0;
    CGFloat width = CGRectGetWidth(self.bounds);
    CGRect body = CGRectMake(0.5, bodyTop + 0.5, width - 1.0, RMClassicBubbleHeight - 1.0);
    UIBezierPath *shape = [UIBezierPath bezierPathWithRoundedRect:body cornerRadius:9.0];
    CGFloat edge = _belowPin ? CGRectGetMinY(body) : CGRectGetMaxY(body);
    CGFloat tip = _belowPin ? 0.5 : CGRectGetMaxY(self.bounds) - 0.5;
    CGFloat overlap = _belowPin ? 1.0 : -1.0;
    CGFloat halfTail = _belowPin ? 7.0 : -7.0;
    [shape moveToPoint:CGPointMake(_tailX - halfTail, edge + overlap)];
    [shape addLineToPoint:CGPointMake(_tailX, tip)];
    [shape addLineToPoint:CGPointMake(_tailX + halfTail, edge + overlap)];
    [shape closePath];

    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSaveGState(ctx);
    [shape addClip];
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    const CGFloat tones[] = {0.40, 0.98, 0.23, 0.98, 0.13, 0.98, 0.05, 0.98};
    const CGFloat stops[] = {0.0, 0.47, 0.49, 1.0};
    CGGradientRef gloss = CGGradientCreateWithColorComponents(gray, tones, stops, 4);
    CGContextDrawLinearGradient(ctx, gloss, CGPointMake(0.0, CGRectGetMinY(body)),
        CGPointMake(0.0, CGRectGetMaxY(body)),
        kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
    CGGradientRelease(gloss);
    CGColorSpaceRelease(gray);
    CGContextRestoreGState(ctx);
}

@end

static RMStreetMask *RMRenderStreetMask(MKMapRect viewport, double scale, BOOL buildings)
{
    // Align each row for both Core Graphics and OpenGL's default unpack alignment.
    NSUInteger width = ((NSUInteger)ceil(viewport.size.width * scale) + 15) & ~(NSUInteger)15;
    NSUInteger height = (NSUInteger)ceil(viewport.size.height * scale);
    NSMutableData *pixels = [NSMutableData dataWithLength:width * height];
    CGContextRef context = CGBitmapContextCreate(pixels.mutableBytes, width, height, 8, width,
                                                  NULL, kCGImageAlphaOnly);
    if (!context) {
        return nil;
    }
    // Row zero is the northern edge of the texture.
    CGContextTranslateCTM(context, 0.0, height);
    CGContextScaleCTM(context, 1.0, -1.0);
    RMDrawStreetLayer(viewport, scale, buildings, context);
    CGContextRelease(context);

    RMStreetMask *mask = [[RMStreetMask alloc] init];
    mask.pixels = pixels;
    mask.width = width;
    mask.height = height;
    viewport.size.width = width / scale;
    viewport.size.height = height / scale;
    mask.viewport = viewport;
    mask.scale = scale;
    return mask;
}

static double RMStreetScale(double cameraScale, BOOL buildings)
{
    // Prefetch a little before streets/buildings become visible. Quantized scales
    // allow the same nearby detail to be reused across a range of pinch positions.
    double minimum = buildings ? 0.038 : 0.012;
    return minimum * pow(1.28, floor(log(MAX(1.0, cameraScale / minimum)) / log(1.28)));
}

@interface RMTransitMapView () <UIGestureRecognizerDelegate>
@property (nonatomic) RMTransitCamera camera;
@property (nonatomic) BOOL busMode;
@property (nonatomic, strong) RMTransitRouteView *routeView;
@property (nonatomic, strong) UIImageView *locationDot;
@property (nonatomic) MKMapPoint locationPoint;
@property (nonatomic, strong) RMStreetMask *roadMask;
@property (nonatomic, strong) RMStreetMask *buildingMask;
@property (nonatomic) BOOL discardPendingMask;
@property (nonatomic) BOOL rendering;
@property (nonatomic) MKMapRect networkBounds;
@property (nonatomic) MKMapPoint pinchAnchor;
@property (nonatomic) double pinchScale;
@property (nonatomic, strong) NSMutableArray *dots;
@property (nonatomic, strong) NSMutableArray *stationLabels;
@property (nonatomic, copy) NSArray *representedStations;
@property (nonatomic, strong) MKPointAnnotation *selectedStation;
@property (nonatomic, strong) UIControl<RMNativeStationCallout> *callout;
@end

@implementation RMTransitMapView

- (instancetype)initWithFrame:(CGRect)frame
{
    return [self initWithFrame:frame busMode:NO];
}

- (instancetype)initWithFrame:(CGRect)frame busMode:(BOOL)busMode
{
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithRed:0.78 green:0.867 blue:0.91 alpha:1.0];
        self.opaque = YES;
        self.clipsToBounds = YES;
        self.busMode = busMode;
        self.networkBounds = busMode ? RMBusMapBounds() : RMTransitMapBounds(nil);
        self.dots = [NSMutableArray arrayWithCapacity:RMMaxStationDots];
        self.stationLabels = [NSMutableArray arrayWithCapacity:RMMaxStationDots];
        self.routeView = [[RMTransitRouteView alloc] initWithFrame:self.bounds];
        self.routeView.busMode = busMode;
        self.routeView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.routeView.contentMode = UIViewContentModeRedraw;
        self.routeView.opaque = NO;
        self.routeView.backgroundColor = [UIColor clearColor];
        self.routeView.userInteractionEnabled = NO;
        [self addSubview:self.routeView];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(panMap:)];
        pan.maximumNumberOfTouches = 1;
        [self addGestureRecognizer:pan];
        UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(pinchMap:)];
        [self addGestureRecognizer:pinch];
        UITapGestureRecognizer *zoom = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(zoomMap:)];
        zoom.numberOfTapsRequired = 2;
        zoom.delegate = self;
        [self addGestureRecognizer:zoom];
        UITapGestureRecognizer *dismiss = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapMap:)];
        dismiss.delegate = self;
        [dismiss requireGestureRecognizerToFail:zoom];
        [self addGestureRecognizer:dismiss];
    }
    return self;
}

- (void)setBusRoute:(RMBusRoute *)busRoute
{
    _busRoute = busRoute;
    [self dismissCallout];
    self.routeView.busRoute = busRoute;
}

- (void)tapMap:(UITapGestureRecognizer *)tap
{
    BOOL hadCallout = self.selectedStation != nil;
    [self dismissCallout];
    if (hadCallout || !self.busMode || self.busRoute || self.camera.scale <= 0.0 ||
        ![self.delegate respondsToSelector:@selector(transitMapView:didTapBusRoutes:)]) {
        return;
    }
    CGPoint point = [tap locationInView:self];
    double scale = self.camera.scale;
    MKMapPoint mapPoint = RMPointAtScreenPoint(self.camera, self.bounds.size, point);
    if (scale < 0.0055) {
        RMTransitCamera camera = {mapPoint, 0.008};
        [self scrollToCamera:camera];
        [self mapDidMove];
        return;
    }
    NSArray *routes = RMBusMapRoutesNear(mapPoint, 8.0 / scale);
    if (routes.count) {
        [self.delegate transitMapView:self didTapBusRoutes:routes];
    }
}

- (void)mapDidMove
{
    if (!self.busMode || self.busRoute) {
        [self updateDots];
    }
    [self.delegate transitMapViewDidMove:self];
}

- (MKMapRect)nearbyBusStopMapRect
{
    CGSize size = self.bounds.size;
    CGFloat visibleHeight = MIN(size.height, self.exposedHeight);
    if (size.width <= 14.0 || visibleHeight <= 14.0 || [self mapDotOpacity] <= 0.01) {
        return MKMapRectNull;
    }
    MKMapRect view = RMViewport(self.camera, size);
    view.size.height = visibleHeight / self.camera.scale;
    double inset = 7.0 / self.camera.scale;
    return MKMapRectInset(view, inset, inset);
}

- (CGFloat)mapDotOpacity
{
    if (self.busMode) {
        return MAX(0.0, MIN(1.0, (self.camera.scale - 0.012) / 0.008));
    }
    return RMStationDotOpacity(self.bounds.size.width, self.camera.scale);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch
{
    for (UIView *view = touch.view; view && view != self; view = view.superview) {
        if ([view isKindOfClass:[UIControl class]]) {
            return NO;
        }
    }
    return YES;
}

- (void)setLine:(RMTransitLine *)line
{
    if (_line != line) {
        _line = line;
        [self dismissCallout];
        self.routeView.line = line;
    }
}

- (void)setExposedHeight:(CGFloat)exposedHeight
{
    _exposedHeight = exposedHeight;
    [self updateDots];
}

- (void)setStationCandidates:(NSArray *)stationCandidates
{
    _stationCandidates = [stationCandidates copy];
    [self updateDots];
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    [self updateMapForCamera];
}

- (void)updateMapForCamera
{
    RMTransitCamera camera = self.camera;
    CGSize size = self.bounds.size;
    if (camera.scale <= 0.0 || size.width <= 0.0 || size.height <= 0.0) {
        return;
    }
    MKMapRect viewport = RMViewport(camera, size);
    MKMapRect padded = MKMapRectInset(viewport, -RMRasterPrefetch / camera.scale,
                                      -RMRasterPrefetch / camera.scale);
    [self.routeView showViewport:viewport scale:camera.scale];
    [self positionStationDots];
    if (self.locationDot) {
        self.locationDot.center = CGPointMake((self.locationPoint.x - viewport.origin.x) * camera.scale,
                                              (self.locationPoint.y - viewport.origin.y) * camera.scale);
    }

    if (!self.routeView.usesStreetMasks) {
        return;
    }
    [self showStreetMask:self.roadMask buildings:NO viewport:viewport];
    [self showStreetMask:self.buildingMask buildings:YES viewport:viewport];
    if (!self.rendering) {
        [self requestStreetMaskForViewport:viewport padded:padded];
    }
}

- (void)showStreetMask:(RMStreetMask *)mask buildings:(BOOL)buildings viewport:(MKMapRect)viewport
{
    double scale = self.camera.scale;
    double start = buildings ? 0.034 : 0.011;
    double ramp = buildings ? 0.010 : 0.004;
    double opacity = MAX(0.0, MIN(1.0, (scale - start) / ramp));
    if (mask && MKMapRectIntersectsRect(mask.viewport, viewport)) {
        // An existing texture remains visible while the next area renders.
        // Feather it if the old sample is stretched far beyond its own scale.
        opacity *= MAX(0.0, MIN(1.0, (2.2 - scale / mask.scale) / 0.6));
    } else {
        opacity = 0.0;
    }
    [self.routeView showStreetMask:opacity > 0.0 ? mask.pixels : nil width:mask.width height:mask.height
                           mapRect:mask ? mask.viewport : MKMapRectNull buildings:buildings opacity:opacity];
}

- (void)requestStreetMaskForViewport:(MKMapRect)viewport padded:(MKMapRect)padded
{
    double scale = self.camera.scale;
    BOOL buildings = NO;
    for (NSUInteger layer = 0; layer < 2; layer++) {
        buildings = layer == 1;
        if (scale < (buildings ? 0.031 : 0.010)) {
            return;
        }
        RMStreetMask *cached = buildings ? self.buildingMask : self.roadMask;
        double ratio = cached ? scale / cached.scale : 0.0;
        if (cached && ratio >= 0.73 && ratio <= 1.40 &&
            MKMapRectContainsRect(cached.viewport, padded)) {
            if (buildings) {
                return;
            }
            continue;
        }
        break;
    }

    double sampleScale = RMStreetScale(scale, buildings);
    self.rendering = YES;
    MKMapRect area = MKMapRectInset(viewport, -RMRasterMargin / scale, -RMRasterMargin / scale);
    __weak RMTransitMapView *weakView = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        @autoreleasepool {
            RMStreetMask *mask = RMRenderStreetMask(area, sampleScale, buildings);
            dispatch_async(dispatch_get_main_queue(), ^{
                RMTransitMapView *view = weakView;
                if (!view) {
                    return;
                }
                view.rendering = NO;
                if (view.discardPendingMask || !mask) {
                    view.discardPendingMask = NO;
                    return;
                }
                MKMapRect current = RMViewport(view.camera, view.bounds.size);
                RMStreetMask *previous = buildings ? view.buildingMask : view.roadMask;
                if (!previous || MKMapRectIntersectsRect(mask.viewport, current)) {
                    if (buildings) {
                        view.buildingMask = mask;
                    } else {
                        view.roadMask = mask;
                    }
                }
                [view updateMapForCamera];
            });
        }
    });
}

- (void)discardCachedMapDetails
{
    self.roadMask = nil;
    self.buildingMask = nil;
    self.discardPendingMask = self.rendering;
    [self.routeView purgeStreetTexture];
}

- (void)showUserLocation:(CLLocationCoordinate2D)coordinate
{
    self.locationPoint = MKMapPointForCoordinate(coordinate);
    if (!self.locationDot) {
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(20.0, 20.0), NO, 0.0);
        [[UIColor colorWithRed:0.20 green:0.48 blue:0.92 alpha:0.28] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 20, 20)] fill];
        [[UIColor whiteColor] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(3, 3, 14, 14)] fill];
        [[UIColor colorWithRed:0.17 green:0.43 blue:0.87 alpha:1.0] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(5, 5, 10, 10)] fill];
        self.locationDot = [[UIImageView alloc] initWithImage:UIGraphicsGetImageFromCurrentImageContext()];
        UIGraphicsEndImageContext();
        self.locationDot.isAccessibilityElement = YES;
        self.locationDot.accessibilityLabel = @"My location";
        [self insertSubview:self.locationDot aboveSubview:self.routeView];
    }
    [self updateMapForCamera];
}

- (CLLocationCoordinate2D)coordinateAtPoint:(CGPoint)point
{
    RMTransitCamera camera = self.camera;
    MKMapPoint location = camera.scale > 0.0 ? RMPointAtScreenPoint(camera, self.bounds.size, point)
                                            : MKMapPointMake(MKMapRectGetMidX(self.networkBounds),
                                                             MKMapRectGetMidY(self.networkBounds));
    return MKCoordinateForMapPoint(location);
}

- (void)fitMapRect:(MKMapRect)area edgePadding:(UIEdgeInsets)padding
{
    if (!MKMapRectIsNull(area) && self.bounds.size.width > 0.0 && self.bounds.size.height > 0.0) {
        [self dismissCallout];
        self.camera = RMFitCamera(area, self.bounds.size, padding);
        [self updateMapForCamera];
        [self mapDidMove];
    }
}

- (void)layoutForTabletWithFrame:(CGRect)frame exposedHeight:(CGFloat)height
{
    CGSize previousSize = self.bounds.size;
    CGFloat previousExposure = MIN(previousSize.height, self.exposedHeight);
    self.frame = frame;
    CGFloat exposure = MIN(frame.size.height, height);
    RMTransitCamera camera = self.camera;
    if (camera.scale > 0.0 && !CGSizeEqualToSize(previousSize, frame.size)) {
        if (previousExposure > 0.0 && exposure > 0.0) {
            // Keep the map point above the drawer in place when the screen rotates.
            camera.center.y += ((frame.size.height - exposure) -
                                (previousSize.height - previousExposure)) / (2.0 * camera.scale);
        }
        self.camera = camera;
    }
    self.exposedHeight = height;
}

- (double)boundedScale:(double)scale
{
    CGSize size = self.bounds.size;
    double minimum = 0.68 * MIN(size.width / MAX(1.0, self.networkBounds.size.width),
                                size.height / MAX(1.0, self.networkBounds.size.height));
    return MAX(minimum, MIN(RMMaximumScale, scale));
}

- (void)scrollToCamera:(RMTransitCamera)camera
{
    // Keep the camera in the transit region when panning across the empty background.
    CGSize size = self.bounds.size;
    double horizontalMargin = size.width / (4.0 * camera.scale);
    double verticalMargin = size.height / (4.0 * camera.scale);
    MKMapRect bounds = MKMapRectInset(self.networkBounds, -horizontalMargin, -verticalMargin);
    camera.center.x = MIN(MKMapRectGetMaxX(bounds), MAX(MKMapRectGetMinX(bounds), camera.center.x));
    camera.center.y = MIN(MKMapRectGetMaxY(bounds), MAX(MKMapRectGetMinY(bounds), camera.center.y));
    BOOL dotsEnteredRange = !self.representedStations.count &&
        RMStationDotOpacity(size.width, self.camera.scale) <= 0.0 &&
        RMStationDotOpacity(size.width, camera.scale) > 0.0;
    self.camera = camera;
    if (dotsEnteredRange) {
        [self updateDots];
    }
    [self updateMapForCamera];
}

- (void)beginMapGesture
{
    [self.delegate transitMapViewWillInteract:self];
    [self dismissCallout];
}

- (void)panMap:(UIPanGestureRecognizer *)pan
{
    if (self.camera.scale <= 0.0) {
        return;
    }
    if (pan.state == UIGestureRecognizerStateBegan) {
        [self beginMapGesture];
    }
    if (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged ||
        pan.state == UIGestureRecognizerStateEnded) {
        CGPoint translation = [pan translationInView:self];
        RMTransitCamera camera = self.camera;
        camera.center.x -= translation.x / camera.scale;
        camera.center.y -= translation.y / camera.scale;
        [self scrollToCamera:camera];
        [pan setTranslation:CGPointMake(0.0, 0.0) inView:self];
    }
    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled ||
        pan.state == UIGestureRecognizerStateFailed) {
        [self mapDidMove];
    }
}

- (void)pinchMap:(UIPinchGestureRecognizer *)pinch
{
    if (self.camera.scale <= 0.0) {
        return;
    }
    CGPoint point = [pinch locationInView:self];
    if (pinch.state == UIGestureRecognizerStateBegan) {
        [self beginMapGesture];
        self.pinchScale = self.camera.scale;
        self.pinchAnchor = RMPointAtScreenPoint(self.camera, self.bounds.size, point);
    } else if (pinch.state == UIGestureRecognizerStateChanged) {
        double scale = [self boundedScale:self.pinchScale * pinch.scale];
        [self scrollToCamera:RMCameraAtAnchor(self.pinchAnchor, self.bounds.size, point, scale)];
    } else if (pinch.state == UIGestureRecognizerStateEnded || pinch.state == UIGestureRecognizerStateCancelled ||
               pinch.state == UIGestureRecognizerStateFailed) {
        [self updateMapForCamera];
        [self mapDidMove];
    }
}

- (void)zoomMap:(UITapGestureRecognizer *)tap
{
    if (self.camera.scale <= 0.0) {
        return;
    }
    [self beginMapGesture];
    CGPoint point = [tap locationInView:self];
    MKMapPoint anchor = RMPointAtScreenPoint(self.camera, self.bounds.size, point);
    double scale = [self boundedScale:self.camera.scale * 1.85];
    [self scrollToCamera:RMCameraAtAnchor(anchor, self.bounds.size, point, scale)];
    [self updateMapForCamera];
    [self mapDidMove];
}

- (CGPoint)screenPointForStation:(MKPointAnnotation *)station
{
    MKMapPoint point = MKMapPointForCoordinate(station.coordinate);
    RMTransitCamera camera = self.camera;
    CGSize size = self.bounds.size;
    return CGPointMake((point.x - camera.center.x) * camera.scale + size.width / 2.0,
                       (point.y - camera.center.y) * camera.scale + size.height / 2.0);
}

- (void)positionStationDots
{
    CGSize size = self.bounds.size;
    CGFloat opacity = [self mapDotOpacity];
    CGRect area = CGRectMake(0.0, 0.0, size.width, MAX(0.0, MIN(self.exposedHeight, size.height)));
    CGPoint points[RMMaxStationDots];
    BOOL shown[RMMaxStationDots];
    NSUInteger count = self.representedStations.count;
    for (NSUInteger index = 0; index < count; index++) {
        points[index] = [self screenPointForStation:[self.representedStations objectAtIndex:index]];
    }
    if (self.busMode) {
        BOOL paired[RMMaxStationDots] = {NO};
        for (NSUInteger i = 0; i < count; i++) {
            if (paired[i]) {
                continue;
            }
            for (NSUInteger j = i + 1; j < count; j++) {
                if (paired[j] || !RMBusStopsShareName([self.representedStations objectAtIndex:i], [self.representedStations objectAtIndex:j])) {
                    continue;
                }
                CGFloat dx = points[j].x - points[i].x, dy = points[j].y - points[i].y;
                CGFloat span = hypot(dx, dy);
                if (span >= RMBusPinSpacing) {
                    continue;
                }
                CGFloat shift = (RMBusPinSpacing - span) / 2.0;
                CGFloat x = span > 0 ? shift * dx / span : shift;
                CGFloat y = span > 0 ? shift * dy / span : 0;
                CGPoint first = CGPointMake(points[i].x - x, points[i].y - y);
                CGPoint second = CGPointMake(points[j].x + x, points[j].y + y);
                if (CGRectContainsPoint(area, first) && CGRectContainsPoint(area, second)) {
                    points[i] = first;
                    points[j] = second;
                }
                paired[i] = paired[j] = YES;
                break;
            }
        }
    }
    for (NSUInteger index = 0; index < count; index++) {
        UIButton *dot = [self.dots objectAtIndex:index];
        CGPoint point = points[index];
        shown[index] = opacity > 0.01 && CGRectContainsPoint(area, point);
        dot.hidden = !shown[index];
        if (shown[index]) {
            dot.center = point;
            dot.alpha = opacity;
        }
    }

    // Use the same bounded marker pool during gestures. Lay labels out without
    // changing which stations are present or allocating any views per frame.
    CGRect occupied[RMMaxStationDots + 1];
    NSUInteger occupiedCount = 0;
    if (area.size.height >= 60.0) {
        occupied[occupiedCount++] = CGRectMake(4.0, area.size.height - 56.0, 52.0, 48.0);
    }
    CGFloat labelOpacity = MAX(0.0, MIN(1.0, (opacity - 0.15) / 0.65));
    area = CGRectInset(area, 3.0, 3.0);
    for (NSUInteger index = 0; index < count; index++) {
        RMMapStationLabel *label = [self.stationLabels objectAtIndex:index];
        CGRect frame = CGRectNull;
        if (shown[index] && labelOpacity > 0.01) {
            CGPoint point = points[index];
            CGFloat y = floor(point.y - (self.busMode ? 6.0 : 10.0));
            for (NSUInteger attempt = 0; attempt < 2; attempt++) {
                BOOL left = attempt == 0 ? label.prefersLeft : !label.prefersLeft;
                CGFloat x = left ? point.x - 10.0 - label.labelWidth : point.x + 10.0;
                CGRect candidate = CGRectMake(floor(x), y, label.labelWidth, self.busMode ? 13.0 : 24.0);
                if (RMLabelFits(candidate, area, occupied, occupiedCount, points, shown, count, index)) {
                    frame = candidate;
                    label.prefersLeft = left;
                    break;
                }
            }
        }
        label.hidden = CGRectIsNull(frame);
        if (!label.hidden) {
            label.frame = frame;
            label.alpha = labelOpacity;
            occupied[occupiedCount++] = CGRectInset(frame, -2.0, -2.0);
        }
    }
}

- (void)updateDots
{
    CGSize size = self.bounds.size;
    CGFloat exposed = MIN(self.exposedHeight, size.height);
    CGFloat opacity = [self mapDotOpacity];
    NSMutableArray *stations = [NSMutableArray arrayWithCapacity:RMMaxStationDots];
    CGPoint placed[RMMaxStationDots];
    CGRect area = CGRectMake(7.0, 7.0, MAX(0.0, size.width - 14.0), MAX(0.0, exposed - 14.0));
    if (opacity > 0.01) {
        for (MKPointAnnotation *station in self.stationCandidates) {
            CGPoint point = [self screenPointForStation:station];
            if (!CGRectContainsPoint(area, point)) {
                continue;
            }
            BOOL crowded = NO;
            for (NSUInteger index = 0; index < stations.count; index++) {
                CGFloat dx = point.x - placed[index].x, dy = point.y - placed[index].y;
                CGFloat spacing = self.busMode ? RMBusPinSpacing : 34.0;
                if (dx * dx + dy * dy < spacing * spacing &&
                    !(self.busMode && RMBusStopsShareName(station, [stations objectAtIndex:index]))) {
                    crowded = YES;
                    break;
                }
            }
            if (!crowded) {
                placed[stations.count] = point;
                [stations addObject:station];
                if (stations.count == RMMaxStationDots) {
                    break;
                }
            }
        }
    }
    if (self.selectedStation && ![stations containsObject:self.selectedStation]) {
        [self dismissCallout];
    }
    self.representedStations = stations;
    for (NSUInteger index = 0; index < stations.count; index++) {
        UIButton *dot;
        if (index == self.dots.count) {
            dot = [UIButton buttonWithType:UIButtonTypeCustom];
            dot.frame = CGRectMake(0.0, 0.0, 34.0, 34.0);
            dot.tag = index;
            [dot addTarget:self action:@selector(selectDot:) forControlEvents:UIControlEventTouchUpInside];
            [self.dots addObject:dot];
            [self addSubview:dot];
            RMMapStationLabel *label = [[RMMapStationLabel alloc] initWithFrame:CGRectZero];
            [self.stationLabels addObject:label];
            [self addSubview:label];
        } else {
            dot = [self.dots objectAtIndex:index];
        }
        MKPointAnnotation *station = [stations objectAtIndex:index];
        [dot setImage:RMStationDotImage(station == self.selectedStation) forState:UIControlStateNormal];
        dot.accessibilityLabel = station.title;
        [[self.stationLabels objectAtIndex:index] setStation:station];
    }
    for (NSUInteger index = stations.count; index < self.dots.count; index++) {
        [[self.dots objectAtIndex:index] setHidden:YES];
        [[self.stationLabels objectAtIndex:index] setHidden:YES];
    }
    [self positionStationDots];
    if (self.selectedStation) {
        [self positionCalloutAnimated:NO];
    }
}

- (void)selectDot:(UIButton *)dot
{
    NSUInteger index = (NSUInteger)dot.tag;
    if (index >= self.representedStations.count) {
        return;
    }
    [self dismissCallout];
    MKPointAnnotation *station = [self.representedStations objectAtIndex:index];
    id<RMTransitMapViewDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(transitMapView:presentStation:fromPinRect:)] &&
        [delegate transitMapView:self presentStation:station fromPinRect:dot.frame]) {
        return;
    }
    if (!self.callout) {
        Class calloutClass;
        if (RMUsesIOS6UIKit()) {
            calloutClass = NSClassFromString(@"UICalloutView");
        } else {
            calloutClass = [RMClassicStationCallout class];
        }
        if (![calloutClass isSubclassOfClass:[UIControl class]] ||
            ![calloutClass instancesRespondToSelector:@selector(setAnchorPoint:boundaryRect:animate:)] ||
            ![calloutClass instancesRespondToSelector:@selector(setMaximumWidth:)] ||
            ![calloutClass instancesRespondToSelector:@selector(setCanAnchorFromBottom:)] ||
            ![calloutClass instancesRespondToSelector:@selector(setTitle:)] ||
            ![calloutClass instancesRespondToSelector:@selector(setSubtitle:)] ||
            ![calloutClass instancesRespondToSelector:@selector(setRightView:)]) {
            [self.delegate transitMapView:self openStation:station];
            return;
        }
        self.callout = [[calloutClass alloc] initWithFrame:CGRectZero];
        if (!self.callout) {
            [self.delegate transitMapView:self openStation:station];
            return;
        }
        [self.callout setCanAnchorFromBottom:YES];
        UIButton *details = [UIButton buttonWithType:UIButtonTypeDetailDisclosure];
        [details sizeToFit];
        [details addTarget:self action:@selector(openCalloutStation) forControlEvents:UIControlEventTouchUpInside];
        details.accessibilityLabel = self.busMode ? @"Stop arrivals" : @"Station details";
        [self.callout setRightView:details];
        self.callout.hidden = YES;
        [self addSubview:self.callout];
    }
    self.selectedStation = station;
    NSString *title = station.title;
    NSString *subtitle = [station isKindOfClass:[RMSubwayStation class]]
        ? [[(RMSubwayStation *)station lines] componentsJoinedByString:@" \u00B7 "] : station.subtitle;
    if (self.busMode && [station isKindOfClass:[RMBusMapStop class]]) {
        RMBusMapStop *busStop = (RMBusMapStop *)station;
        NSArray *directions = busStop.focusedDirection ? @[busStop.focusedDirection] : [busStop routeDirections];
        if (directions.count) {
            NSDictionary *direction = [directions objectAtIndex:0];
            RMBusRoute *route = self.routeView.busRoute ?: [direction objectForKey:@"route"];
            NSString *travel = RMBusTravelDirection(route, direction, [busStop.stop objectAtIndex:0]);
            if (travel.length) {
                title = [NSString stringWithFormat:@"%@ · %@", travel, title];
            }
            NSString *terminal = [[direction objectForKey:@"terminal"] stringByReplacingOccurrencesOfString:@" (Last stop)" withString:@""];
            subtitle = [NSString stringWithFormat:@"%@ toward %@", route.code, terminal];
        }
    }
    [self.callout setTitle:title];
    [self.callout setSubtitle:subtitle];
    [dot setImage:RMStationDotImage(YES) forState:UIControlStateNormal];
    [self positionCalloutAnimated:YES];
    [self.delegate transitMapView:self didSelectStation:station];
}

- (void)positionCalloutAnimated:(BOOL)animated
{
    CGPoint point = [self screenPointForStation:self.selectedStation];
    NSUInteger index = [self.representedStations indexOfObjectIdenticalTo:self.selectedStation];
    if (index != NSNotFound) {
        point = [(UIButton *)[self.dots objectAtIndex:index] center];
    }
    CGFloat exposed = MIN(self.exposedHeight, self.bounds.size.height);
    CGRect usable = CGRectInset(CGRectMake(0.0, 0.0, self.bounds.size.width, exposed), 5.0, 3.0);
    self.callout.hidden = usable.size.width < 80.0 || usable.size.height < 66.0;
    if (!self.callout.hidden) {
        [self.callout setMaximumWidth:usable.size.width];
        [self.callout setAnchorPoint:point boundaryRect:usable animate:NO];
        [self bringSubviewToFront:self.callout];
        if (animated && !self.callout.hidden && [UIView areAnimationsEnabled]) {
            [self.callout layoutIfNeeded];
            [self animateCalloutFromPoint:point];
        }
    } else {
        [self.callout.layer removeAnimationForKey:RMCalloutAppearanceKey];
    }
}

- (void)animateCalloutFromPoint:(CGPoint)point
{
    CALayer *layer = self.callout.layer;
    CGPoint pivot = CGPointMake(point.x - layer.position.x, point.y - layer.position.y);
    NSMutableArray *transforms = [NSMutableArray arrayWithCapacity:4];
    // Scale around the selected dot even when the bubble is offset to fit the map edge.
    for (NSNumber *value in @[@0.30, @1.07, @0.97, @1.0]) {
        CGFloat scale = value.doubleValue;
        CATransform3D transform = CATransform3DMakeScale(scale, scale, 1.0);
        transform.m41 = pivot.x * (1.0 - scale);
        transform.m42 = pivot.y * (1.0 - scale);
        [transforms addObject:[NSValue valueWithCATransform3D:transform]];
    }
    CAKeyframeAnimation *pop = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
    pop.values = transforms;
    pop.keyTimes = @[@0.0, @0.57, @0.79, @1.0];
    pop.duration = 0.24;
    pop.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [layer addAnimation:pop forKey:RMCalloutAppearanceKey];
}

- (void)dismissCallout
{
    if (self.selectedStation) {
        NSUInteger index = [self.representedStations indexOfObjectIdenticalTo:self.selectedStation];
        if (index != NSNotFound && index < self.dots.count) {
            [[self.dots objectAtIndex:index] setImage:RMStationDotImage(NO) forState:UIControlStateNormal];
        }
        self.selectedStation = nil;
        [self.callout.layer removeAnimationForKey:RMCalloutAppearanceKey];
        self.callout.hidden = YES;
        [self.delegate transitMapView:self didSelectStation:nil];
    }
}

- (void)openCalloutStation
{
    if (self.selectedStation) {
        [self.delegate transitMapView:self openStation:self.selectedStation];
    }
}

@end
