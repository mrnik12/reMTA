#import "RMPlatformUI.h"
#include <math.h>

BOOL RMUsesIOS6UIKit(void)
{
    return [[[UIDevice currentDevice] systemVersion] intValue] >= 6;
}

UIImage *RMFavoriteBarImage(BOOL filled)
{
    static UIImage *solidStar;
    static UIImage *outlineStar;
    UIImage *cached = filled ? solidStar : outlineStar;
    if (cached) {
        return cached;
    }

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(16.0, 16.0), NO, 0.0);
    UIBezierPath *star = [UIBezierPath bezierPath];
    for (NSUInteger point = 0; point < 10; point++) {
        CGFloat angle = -M_PI_2 + point * M_PI / 5.0;
        CGFloat radius = point % 2 == 0 ? 7.0 : 3.2;
        CGPoint vertex = CGPointMake(8.0 + cos(angle) * radius, 8.0 + sin(angle) * radius);
        if (point == 0) {
            [star moveToPoint:vertex];
        } else {
            [star addLineToPoint:vertex];
        }
    }
    [star closePath];
    if (filled) {
        [[UIColor whiteColor] setFill];
        [star fill];
    } else {
        [[UIColor whiteColor] setStroke];
        star.lineWidth = 1.2;
        star.lineJoinStyle = kCGLineJoinRound;
        [star stroke];
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (filled) {
        solidStar = image;
    } else {
        outlineStar = image;
    }
    return image;
}

static CGFloat RMGrainSample(uint32_t *state)
{
    *state = *state * 1664525U + 1013904223U;
    return (*state >> 16) / 65535.0 - 0.5;
}

static UIImage *RMAluminumBarImage(CGFloat height)
{
    UIScreen *screen = [UIScreen mainScreen];
    CGFloat width = MAX(screen.bounds.size.width, screen.bounds.size.height);
    CGFloat pixel = 1.0 / screen.scale;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(width, height), YES, screen.scale);
    CGContextRef context = UIGraphicsGetCurrentContext();

    // A smooth silver face with a slightly cooler lower half.
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    const CGFloat shades[] = {
        0.955, 0.957, 0.961, 1.0,
        0.943, 0.945, 0.950, 1.0,
        0.911, 0.915, 0.924, 1.0,
        0.858, 0.865, 0.880, 1.0,
        0.795, 0.804, 0.823, 1.0,
        0.764, 0.774, 0.796, 1.0
    };
    const CGFloat stops[] = {0.0, 0.12, 0.31, 0.56, 0.83, 1.0};
    CGGradientRef light = CGGradientCreateWithColorComponents(rgb, shades, stops, 6);
    CGContextDrawLinearGradient(context, light, CGPointZero, CGPointMake(0, height), 0);
    CGGradientRelease(light);

    // A trace of horizontal grain, drawn at one physical pixel per hairline.
    uint32_t seed = 0x524D5441U;
    CGContextSetShouldAntialias(context, NO);
    for (CGFloat y = 2.0 * pixel; y < height - 3.0; y += pixel) {
        CGFloat base = RMGrainSample(&seed) * 0.009;
        CGFloat variation = RMGrainSample(&seed) * 0.003;
        for (CGFloat x = 0.0; x < width; x += 4.0) {
            variation = variation * 0.86 + RMGrainSample(&seed) * 0.0015;
            CGFloat tone = base + variation;
            CGContextSetGrayFillColor(context, tone > 0 ? 1.0 : 0.0, fabs(tone));
            CGContextFillRect(context, CGRectMake(x, y, MIN(4.0, width - x), pixel));
        }
    }

    // A narrow highlight and a feathered seam suggest thickness without a bevel.
    CGContextSetGrayFillColor(context, 1.0, 0.72);
    CGContextFillRect(context, CGRectMake(0, 0, width, pixel));
    CGContextSetGrayFillColor(context, 1.0, 0.26);
    CGContextFillRect(context, CGRectMake(0, pixel, width, pixel));
    const CGFloat shadow[] = {0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.14};
    CGGradientRef seam = CGGradientCreateWithColorComponents(rgb, shadow, NULL, 2);
    CGContextDrawLinearGradient(context, seam, CGPointMake(0, height - 3.0), CGPointMake(0, height), 0);
    CGGradientRelease(seam);
    CGColorSpaceRelease(rgb);

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image resizableImageWithCapInsets:UIEdgeInsetsMake(1.0, 0.0, 3.0, 0.0)];
}

static UIImage *RMStandardAluminumBarImage(void)
{
    static UIImage *image;
    if (!image) {
        image = RMAluminumBarImage(44.0);
    }
    return image;
}

UIColor *RMBrushedBarButtonTint(void)
{
    return [UIColor colorWithWhite:0.38 alpha:1.0];
}

void RMInstallIOS5BarAppearance(void)
{
    UINavigationBar *bar = [UINavigationBar appearance];
    bar.tintColor = RMBrushedBarButtonTint();
    [bar setBackgroundImage:RMStandardAluminumBarImage() forBarMetrics:UIBarMetricsDefault];
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPhone) {
        [bar setBackgroundImage:RMAluminumBarImage(32.0) forBarMetrics:UIBarMetricsLandscapePhone];
    }
    bar.titleTextAttributes = @{
        UITextAttributeTextColor: [UIColor colorWithWhite:0.18 alpha:1.0],
        UITextAttributeTextShadowColor: [UIColor colorWithWhite:1.0 alpha:0.72],
        UITextAttributeTextShadowOffset: [NSValue valueWithUIOffset:UIOffsetMake(0.0, 1.0)]
    };
}

void RMStyleMapDrawerBar(UIToolbar *toolbar, UILabel *heading)
{
    if (RMUsesIOS6UIKit()) {
        return;
    }
    toolbar.tintColor = RMBrushedBarButtonTint();
    [toolbar setBackgroundImage:RMStandardAluminumBarImage()
             forToolbarPosition:UIToolbarPositionAny barMetrics:UIBarMetricsDefault];
    heading.textColor = [UIColor colorWithWhite:0.18 alpha:1.0];
    heading.shadowColor = [UIColor colorWithWhite:1.0 alpha:0.72];
    heading.shadowOffset = CGSizeMake(0.0, 1.0);
}

static BOOL RMAllowsLegacyOrientation(UIInterfaceOrientation orientation)
{
    return UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad || orientation == UIInterfaceOrientationPortrait;
}

@implementation RMViewController

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation
{
    return RMAllowsLegacyOrientation(orientation);
}

@end

@implementation RMTableViewController {
    UIView *_pullHeader;
    UILabel *_pullLabel;
    UIActivityIndicatorView *_pullSpinner;
    SEL _pullAction;
    BOOL _pullArmed;
    BOOL _pullRefreshing;
    UIEdgeInsets _pullOriginalInset;
}

- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)orientation
{
    return RMAllowsLegacyOrientation(orientation);
}

// The legacy toolchain lacks Clang's availability runtime. The OS check guards these calls.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunguarded-availability"
- (void)setManualRefreshAction:(SEL)action enabled:(BOOL)enabled
{
    if (RMUsesIOS6UIKit()) {
        if (enabled && !self.refreshControl) {
            self.refreshControl = [[UIRefreshControl alloc] init];
            [self.refreshControl addTarget:self action:action forControlEvents:UIControlEventValueChanged];
        } else if (!enabled) {
            self.refreshControl = nil;
        }
        return;
    }

    UITableView *table = self.tableView;
    if (enabled && _pullHeader.superview != table) {
        _pullAction = action;
        table.alwaysBounceVertical = YES;
        _pullHeader = [[UIView alloc] initWithFrame:CGRectMake(0, -56, table.bounds.size.width, 56)];
        _pullHeader.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _pullHeader.userInteractionEnabled = NO;
        _pullLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, table.bounds.size.width, 56)];
        _pullLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _pullLabel.backgroundColor = [UIColor clearColor];
        _pullLabel.textAlignment = UITextAlignmentCenter;
        _pullLabel.font = [UIFont boldSystemFontOfSize:13];
        _pullLabel.textColor = [UIColor darkGrayColor];
        _pullLabel.text = @"↓  Pull to refresh";
        [_pullHeader addSubview:_pullLabel];
        _pullSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
        _pullSpinner.center = CGPointMake(28, 28);
        [_pullHeader addSubview:_pullSpinner];
        [table addSubview:_pullHeader];
        [table.panGestureRecognizer addTarget:self action:@selector(handleLegacyPull:)];
    } else if (!enabled && _pullHeader) {
        [self endManualRefresh];
        [table.panGestureRecognizer removeTarget:self action:@selector(handleLegacyPull:)];
        [_pullHeader removeFromSuperview];
        _pullHeader = nil;
        _pullLabel = nil;
        _pullSpinner = nil;
        _pullArmed = NO;
    }
}

- (void)endManualRefresh
{
    if (RMUsesIOS6UIKit()) {
        [self.refreshControl endRefreshing];
    } else if (_pullRefreshing) {
        _pullRefreshing = NO;
        [_pullSpinner stopAnimating];
        _pullLabel.text = @"↓  Pull to refresh";
        self.tableView.contentInset = _pullOriginalInset;
    }
}
#pragma clang diagnostic pop

- (void)handleLegacyPull:(UIPanGestureRecognizer *)pan
{
    if (_pullRefreshing) {
        return;
    }
    UITableView *table = self.tableView;
    if (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged) {
        CGFloat distance = -table.contentOffset.y - table.contentInset.top;
        _pullArmed = distance >= 56.0;
        _pullLabel.text = _pullArmed ? @"↑  Release to refresh" : @"↓  Pull to refresh";
    } else if (pan.state == UIGestureRecognizerStateEnded && _pullArmed) {
        _pullArmed = NO;
        _pullRefreshing = YES;
        _pullOriginalInset = table.contentInset;
        UIEdgeInsets inset = _pullOriginalInset;
        inset.top += 56.0;
        table.contentInset = inset;
        _pullLabel.text = @"Refreshing…";
        [_pullSpinner startAnimating];
        [[UIApplication sharedApplication] sendAction:_pullAction to:self from:table forEvent:nil];
    } else {
        _pullArmed = NO;
        _pullLabel.text = @"↓  Pull to refresh";
    }
}

@end
