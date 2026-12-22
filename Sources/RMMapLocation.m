#import "RMPlatformUI.h"
#import "RMMapLocation.h"
#import <MapKit/MapKit.h>
#include <math.h>

const CGFloat RMLocationButtonSize = 44.0;

// iOS 6 exposes its tracking arrow on the stock item. Use the image only so
// the offline map does not need an MKMapView or continuous tracking.
@interface MKUserTrackingBarButtonItem (RMLocationArtwork)
- (UIImage *)_trackingNoneImage;
- (UIImage *)_trackingEmptyImage;
@end

static UIImage *RMLocationArrow(void)
{
    if (RMUsesIOS6UIKit()) {
        MKUserTrackingBarButtonItem *source = [[MKUserTrackingBarButtonItem alloc] initWithMapView:nil];
        UIImage *arrow = nil;
        if ([source respondsToSelector:@selector(_trackingNoneImage)]) {
            arrow = [source _trackingNoneImage];
        }
        if (!arrow && [source respondsToSelector:@selector(_trackingEmptyImage)]) {
            arrow = [source _trackingEmptyImage];
        }
        if (arrow) {
            return arrow;
        }
    }

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(18.0, 18.0), NO, 0.0);
    UIBezierPath *shape = [UIBezierPath bezierPath];
    [shape moveToPoint:CGPointMake(1.5, 9.0)];
    [shape addLineToPoint:CGPointMake(16.0, 2.0)];
    [shape addLineToPoint:CGPointMake(9.0, 16.5)];
    [shape addLineToPoint:CGPointMake(7.5, 10.5)];
    [shape closePath];
    [[UIColor whiteColor] setFill];
    [shape fill];
    UIImage *fallback = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return fallback;
}

static UIImage *RMLocationButtonFace(UIImage *arrow, BOOL pressed)
{
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(RMLocationButtonSize, RMLocationButtonSize), NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGRect face = CGRectMake(3.5, 5.5, 37.0, 32.0);
    UIBezierPath *border = [UIBezierPath bezierPathWithRoundedRect:face cornerRadius:6.0];
    CGContextSaveGState(context);
    CGContextSetShadowWithColor(context, CGSizeMake(0, 1), 1.5,
                               [UIColor colorWithWhite:0.0 alpha:0.33].CGColor);
    [[UIColor colorWithWhite:0.72 alpha:1.0] setFill];
    [border fill];
    CGContextRestoreGState(context);
    CGContextSaveGState(context);
    [border addClip];
    CGFloat tones[] = {0.98, 1.0, 0.89, 1.0, 0.83, 1.0, 0.72, 1.0};
    if (pressed) {
        tones[0] = 0.80; tones[2] = 0.75; tones[4] = 0.73; tones[6] = 0.68;
    }
    const CGFloat stops[] = {0.0, 0.49, 0.51, 1.0};
    CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
    CGGradientRef gradient;
    if (RMUsesIOS6UIKit()) {
        gradient = CGGradientCreateWithColorComponents(gray, tones, stops, 4);
    } else {
        const CGFloat legacyTones[] = {pressed ? 0.78 : 1.0, 1.0, pressed ? 0.54 : 0.64, 1.0};
        gradient = CGGradientCreateWithColorComponents(gray, legacyTones, NULL, 2);
    }
    CGContextDrawLinearGradient(context, gradient, CGPointMake(0, CGRectGetMinY(face)),
                                CGPointMake(0, CGRectGetMaxY(face)), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(gray);
    CGContextRestoreGState(context);
    [[UIColor colorWithWhite:0.39 alpha:0.85] setStroke];
    border.lineWidth = 1.0;
    [border stroke];

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(18.0, 18.0), NO, 0.0);
    CGRect glyph = CGRectMake(0, 0, 18, 18);
    [arrow drawInRect:glyph];
    [[UIColor colorWithWhite:0.24 alpha:1.0] setFill];
    UIRectFillUsingBlendMode(glyph, kCGBlendModeSourceIn);
    UIImage *darkArrow = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    [darkArrow drawInRect:CGRectMake(13, 12.5, 18, 18)];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

UIButton *RMMapLocationButton(id target, SEL action)
{
    static UIImage *normal, *highlighted;
    if (!normal) {
        UIImage *arrow = RMLocationArrow();
        normal = RMLocationButtonFace(arrow, NO);
        highlighted = RMLocationButtonFace(arrow, YES);
    }
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    [button setImage:normal forState:UIControlStateNormal];
    [button setImage:highlighted forState:UIControlStateHighlighted];
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    button.accessibilityLabel = @"Recenter on my location";
    return button;
}

void RMShowMapLocationMessage(NSString *message)
{
    [[[UIAlertView alloc] initWithTitle:@"My Location" message:message delegate:nil
        cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
}

static NSString *RMLocationPermissionMessage(void)
{
    if (RMUsesIOS6UIKit()) {
        return @"Allow reMTA to use your location in Settings under Privacy > Location Services.";
    }
    return @"Allow reMTA to use your location in Settings under Location Services.";
}
static NSString *const RMLocationUnavailableMessage = @"Your location is unavailable right now. Tap the arrow to try again.";

@interface RMMapLocationRequest () <CLLocationManagerDelegate>
@end

static CLLocation *RMLastMapLocation;

@implementation RMMapLocationRequest {
    CLLocationManager *_manager;
    void (^_completion)(CLLocation *, NSString *);
}

- (void)startUsingCachedLocation:(BOOL)useCache completion:(void (^)(CLLocation *, NSString *))completion
{
    _completion = [completion copy];
    CLAuthorizationStatus status = [CLLocationManager authorizationStatus];
    if (![CLLocationManager locationServicesEnabled] || status == kCLAuthorizationStatusDenied ||
        status == kCLAuthorizationStatusRestricted) {
        [self finishWithFix:nil message:RMLocationPermissionMessage()];
        return;
    }
    if (useCache && status == kCLAuthorizationStatusAuthorized && RMLastMapLocation &&
        fabs([RMLastMapLocation.timestamp timeIntervalSinceNow]) <= 60.0) {
        [self finishWithFix:RMLastMapLocation message:nil];
        return;
    }
    if (!_manager) {
        _manager = [[CLLocationManager alloc] init];
        _manager.delegate = self;
        _manager.desiredAccuracy = kCLLocationAccuracyHundredMeters;
        [_manager startUpdatingLocation];
        if (status == kCLAuthorizationStatusAuthorized && _manager) {
            [self scheduleTimeout];
        }
    }
}

- (void)scheduleTimeout
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(timedOut:) object:nil];
    [self performSelector:@selector(timedOut:) withObject:nil afterDelay:20.0];
}

- (void)timedOut:(id)sender
{
    [self finishWithFix:nil message:RMLocationUnavailableMessage];
}

- (void)cancel
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(timedOut:) object:nil];
    _manager.delegate = nil;
    [_manager stopUpdatingLocation];
    _manager = nil;
    _completion = nil;
}

- (void)finishWithFix:(CLLocation *)fix message:(NSString *)message
{
    void (^callback)(CLLocation *, NSString *) = _completion;
    [self cancel];
    if (callback) {
        callback(fix, message);
    }
}

- (void)locationManager:(CLLocationManager *)manager didChangeAuthorizationStatus:(CLAuthorizationStatus)status
{
    if (manager != _manager) {
        return;
    }
    if (status == kCLAuthorizationStatusAuthorized) {
        [self scheduleTimeout];
    } else if (status == kCLAuthorizationStatusDenied || status == kCLAuthorizationStatusRestricted) {
        [self finishWithFix:nil message:RMLocationPermissionMessage()];
    }
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error
{
    if (manager == _manager && error.code != kCLErrorLocationUnknown) {
        NSString *message = error.code == kCLErrorDenied ? RMLocationPermissionMessage() : RMLocationUnavailableMessage;
        [self finishWithFix:nil message:message];
    }
}

- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray *)locations
{
    [self acceptLocation:[locations lastObject] fromManager:manager];
}

- (void)locationManager:(CLLocationManager *)manager didUpdateToLocation:(CLLocation *)newLocation
           fromLocation:(CLLocation *)oldLocation
{
    [self acceptLocation:newLocation fromManager:manager];
}

- (void)acceptLocation:(CLLocation *)fix fromManager:(CLLocationManager *)manager
{
    if (manager != _manager || !fix || fix.horizontalAccuracy < 0.0 || fix.horizontalAccuracy > 2000.0 ||
        fabs([fix.timestamp timeIntervalSinceNow]) > 30.0 || !CLLocationCoordinate2DIsValid(fix.coordinate)) {
        return;
    }
    RMLastMapLocation = fix;
    [self finishWithFix:fix message:nil];
}

@end

