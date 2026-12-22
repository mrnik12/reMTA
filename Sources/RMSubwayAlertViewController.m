#import "RMSubwayAlertViewController.h"
#import "RMBusRoutes.h"
#import "RMRouteBulletsView.h"
#import "RMSubwayAlerts.h"
#import "RMTransitMap.h"
#import <CoreText/CoreText.h>

static NSString *const RMInlineRouteImageAttribute = @"RMInlineRouteImage";
static const CGFloat RMInlineRouteSize = 15.0;
static const CGFloat RMAlertInset = 10.0;

static void RMInlineRouteDeallocate(void *context __unused) {}
static CGFloat RMInlineRouteAscent(void *context __unused) { return RMInlineRouteSize - 1.0; }
static CGFloat RMInlineRouteDescent(void *context __unused) { return 2.0; }
static CGFloat RMInlineRouteWidth(void *context __unused) { return RMInlineRouteSize + 3.0; }

static NSDictionary *RMAlertTextAttributes(UIFont *font, UIColor *color)
{
    CTFontRef textFont = CTFontCreateWithName((__bridge CFStringRef)font.fontName, font.pointSize, NULL);
    NSDictionary *attributes = @{
        (__bridge NSString *)kCTFontAttributeName: (__bridge id)textFont,
        (__bridge NSString *)kCTForegroundColorAttributeName: (__bridge id)color.CGColor
    };
    CFRelease(textFont);
    return attributes;
}

@interface RMAlertTextLayout : NSObject
@property (nonatomic, copy) NSString *spokenText;
- (instancetype)initWithText:(NSAttributedString *)text spokenText:(NSString *)spokenText;
- (CGFloat)heightAtWidth:(CGFloat)width;
- (void)drawInContext:(CGContextRef)context bounds:(CGRect)bounds;
@end

@implementation RMAlertTextLayout {
    CTFramesetterRef _framesetter;
}

- (instancetype)initWithText:(NSAttributedString *)text spokenText:(NSString *)spokenText
{
    self = [super init];
    if (self) {
        _framesetter = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)text);
        _spokenText = [spokenText copy];
    }
    return self;
}

- (void)dealloc
{
    if (_framesetter) {
        CFRelease(_framesetter);
    }
}

- (CGFloat)heightAtWidth:(CGFloat)width
{
    CGSize size = CTFramesetterSuggestFrameSizeWithConstraints(_framesetter, CFRangeMake(0, 0), NULL,
        CGSizeMake(width, CGFLOAT_MAX), NULL);
    return ceil(size.height) + 2.0;
}

- (void)drawInContext:(CGContextRef)context bounds:(CGRect)bounds
{
    CGContextSaveGState(context);
    CGContextTranslateCTM(context, 0.0, bounds.size.height);
    CGContextScaleCTM(context, 1.0, -1.0);
    CGContextSetTextMatrix(context, CGAffineTransformIdentity);
    CGPathRef path = CGPathCreateWithRect(bounds, NULL);
    CTFrameRef frame = CTFramesetterCreateFrame(_framesetter, CFRangeMake(0, 0), path, NULL);
    CTFrameDraw(frame, context);

    CFArrayRef lines = CTFrameGetLines(frame);
    for (CFIndex index = 0; index < CFArrayGetCount(lines); index++) {
        CTLineRef line = CFArrayGetValueAtIndex(lines, index);
        CGPoint origin;
        CTFrameGetLineOrigins(frame, CFRangeMake(index, 1), &origin);
        CFArrayRef runs = CTLineGetGlyphRuns(line);
        for (CFIndex runIndex = 0; runIndex < CFArrayGetCount(runs); runIndex++) {
            CTRunRef run = CFArrayGetValueAtIndex(runs, runIndex);
            NSDictionary *attributes = (__bridge NSDictionary *)CTRunGetAttributes(run);
            UIImage *image = [attributes objectForKey:RMInlineRouteImageAttribute];
            if (image && CTRunGetGlyphCount(run)) {
                CGPoint position;
                CTRunGetPositions(run, CFRangeMake(0, 1), &position);
                CGRect rect = CGRectMake(floor(origin.x + position.x + 1.0), floor(origin.y + position.y - 1.0),
                    RMInlineRouteSize, RMInlineRouteSize);
                CGContextDrawImage(context, rect, image.CGImage);
            }
        }
    }
    CFRelease(frame);
    CGPathRelease(path);
    CGContextRestoreGState(context);
}

@end

static void RMAppendAlertText(NSMutableAttributedString *output, NSMutableString *spoken,
                              NSString *text, NSDictionary *attributes)
{
    static NSRegularExpression *tokens;
    if (!tokens) {
        tokens = [NSRegularExpression regularExpressionWithPattern:@"\\[([A-Z0-9]{1,3})\\]" options:0 error:NULL];
    }
    NSUInteger cursor = 0;
    for (NSTextCheckingResult *match in [tokens matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
        NSString *route = [text substringWithRange:[match rangeAtIndex:1]];
        NSString *bullet = route;
        NSString *spokenRoute = [NSString stringWithFormat:@"%@ train", route];
        if ([route isEqualToString:@"H"] || [route isEqualToString:@"FS"] || [route isEqualToString:@"GS"]) {
            bullet = @"S";
            spokenRoute = [@{@"H": @"Rockaway Shuttle", @"FS": @"Franklin Avenue Shuttle",
                            @"GS": @"42nd Street Shuttle"} objectForKey:route];
        } else if ([route isEqualToString:@"SI"] || [route isEqualToString:@"SIR"]) {
            bullet = @"SIR";
            spokenRoute = @"Staten Island Railway";
        } else if ([route isEqualToString:@"6X"] || [route isEqualToString:@"7X"] || [route isEqualToString:@"FX"]) {
            spokenRoute = [NSString stringWithFormat:@"%@ express train", [route substringToIndex:1]];
        }
        UIImage *image = RMRouteBulletImage(bullet);
        if (!image.CGImage) {
            continue;
        }
        NSString *prefix = [text substringWithRange:NSMakeRange(cursor, match.range.location - cursor)];
        [output appendAttributedString:[[NSAttributedString alloc] initWithString:prefix attributes:attributes]];
        [spoken appendString:prefix];
        // An object replacement character lets Core Text wrap the image as one glyph.
        CTRunDelegateCallbacks callbacks = {kCTRunDelegateVersion1, RMInlineRouteDeallocate, RMInlineRouteAscent,
                                             RMInlineRouteDescent, RMInlineRouteWidth};
        CTRunDelegateRef delegate = CTRunDelegateCreate(&callbacks, NULL);
        NSDictionary *imageAttributes = @{
            (__bridge NSString *)kCTRunDelegateAttributeName: (__bridge id)delegate,
            (__bridge NSString *)kCTForegroundColorAttributeName: (__bridge id)[UIColor clearColor].CGColor,
            RMInlineRouteImageAttribute: image
        };
        [output appendAttributedString:[[NSAttributedString alloc] initWithString:@"\uFFFC" attributes:imageAttributes]];
        CFRelease(delegate);
        if (!prefix.length && cursor > 0) {
            [spoken appendString:@", "];
        }
        [spoken appendString:spokenRoute];
        cursor = NSMaxRange(match.range);
    }
    NSString *suffix = [text substringFromIndex:cursor];
    [output appendAttributedString:[[NSAttributedString alloc] initWithString:suffix attributes:attributes]];
    [spoken appendString:suffix];
}

@interface RMAlertTextView : UIView
@property (nonatomic, strong) RMAlertTextLayout *layout;
@end

@implementation RMAlertTextView
- (void)drawRect:(CGRect)rect
{
    [self.layout drawInContext:UIGraphicsGetCurrentContext() bounds:self.bounds];
}
@end

@interface RMAlertTextCell : UITableViewCell
@property (nonatomic, strong) RMAlertTextView *alertTextView;
@property (nonatomic) CGFloat textWidth;
@end

@implementation RMAlertTextCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier
{
    self = [super initWithStyle:style reuseIdentifier:identifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.isAccessibilityElement = YES;
        self.alertTextView = [[RMAlertTextView alloc] initWithFrame:CGRectZero];
        self.alertTextView.backgroundColor = [UIColor clearColor];
        self.alertTextView.opaque = NO;
        self.alertTextView.contentMode = UIViewContentModeRedraw;
        [self.contentView addSubview:self.alertTextView];
    }
    return self;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat x = RMAlertInset;
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
        x = MAX(x, floor((self.contentView.bounds.size.width - self.textWidth) / 2.0));
    }
    self.alertTextView.frame = CGRectMake(x, RMAlertInset, self.textWidth,
        MAX(0.0, self.contentView.bounds.size.height - 2.0 * RMAlertInset));
}

@end

@interface RMSubwayAlertViewController ()
@property (nonatomic, copy) NSString *line;
@property (nonatomic, strong) RMSubwayStation *station;
@property (nonatomic, strong) RMTransitLine *transitLine;
@property (nonatomic, strong) RMBusRoute *busRoute;
@property (nonatomic, strong) NSTimer *refreshTimer;
@property (nonatomic, copy) NSArray *alerts;
@property (nonatomic, copy) NSArray *textLayouts;
@property (nonatomic, copy) NSString *statusText;
@property (nonatomic) BOOL loadingAlerts;
@property (nonatomic) CGFloat previousTableWidth;
@end

@implementation RMSubwayAlertViewController

- (instancetype)initWithLine:(NSString *)line station:(RMSubwayStation *)station alerts:(NSArray *)alerts
{
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        self.title = [NSString stringWithFormat:@"%@ Alerts", line];
        self.line = line;
        self.station = station;
        self.statusText = @"Loading service alerts…";
        [self setDisplayedAlerts:alerts];
    }
    return self;
}

- (instancetype)initWithTransitLine:(RMTransitLine *)line alerts:(NSArray *)alerts
{
    self = [self initWithLine:line.bullet station:nil alerts:alerts];
    if (self) {
        self.transitLine = line;
        self.title = @"Alerts";
    }
    return self;
}

- (instancetype)initWithBusRoute:(RMBusRoute *)route alerts:(NSArray *)alerts
{
    self = [self initWithLine:route.code station:nil alerts:alerts];
    if (self) {
        self.busRoute = route;
        self.title = @"Alerts";
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    [self setManualRefreshAction:@selector(refreshAlerts) enabled:YES];
    if (self.transitLine || self.busRoute) {
        UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, self.tableView.bounds.size.width, 44.0)];
        CGFloat left = 19.0;
        if (self.transitLine) {
            UIImageView *bullet = [[UIImageView alloc] initWithImage:RMRouteBulletImage(self.transitLine.bullet)];
            bullet.frame = CGRectMake(left, 12.0, RMRouteBulletSize, RMRouteBulletSize);
            [header addSubview:bullet];
            left = 47.0;
        }
        UILabel *name = [[UILabel alloc] initWithFrame:CGRectMake(left, 0.0, header.bounds.size.width - left - 15.0, 44.0)];
        name.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        name.backgroundColor = [UIColor clearColor];
        name.font = [UIFont boldSystemFontOfSize:15.0];
        name.textColor = [UIColor darkGrayColor];
        name.numberOfLines = 2;
        name.text = self.busRoute ? [NSString stringWithFormat:@"%@ %@", self.busRoute.code, self.busRoute.name] : self.transitLine.name;
        [header addSubview:name];
        self.tableView.tableHeaderView = header;
    }
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self refreshAlerts];
    if ((self.transitLine || self.busRoute) && !self.refreshTimer) {
        self.refreshTimer = [NSTimer scheduledTimerWithTimeInterval:60.0 target:self
            selector:@selector(refreshTimerDidFire:) userInfo:nil repeats:YES];
    }
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    [self.refreshTimer invalidate];
    self.refreshTimer = nil;
}

- (void)refreshAlerts
{
    if (self.loadingAlerts) {
        return;
    }
    self.loadingAlerts = YES;
    __weak RMSubwayAlertViewController *controller = self;
    NSString *routeKey = self.busRoute.routeID ?: self.transitLine.routeID ?: self.line;
    void (^finish)(NSDictionary *) = ^(NSDictionary *alertsByLine) {
        RMSubwayAlertViewController *current = controller;
        NSArray *alerts = [alertsByLine objectForKey:routeKey];
        NSString *unavailable = @"Service alerts unavailable. Pull to retry.";
        NSString *status = alertsByLine ? @"No current service alerts." : unavailable;
        BOOL changed = (current.alerts != alerts && ![current.alerts isEqualToArray:alerts]) ||
            ![current.statusText isEqualToString:status];
        current.loadingAlerts = NO;
        if (changed) {
            current.statusText = status;
            [current setDisplayedAlerts:alerts];
            [current.tableView reloadData];
        }
        [current endManualRefresh];
    };
    if (self.busRoute) {
        [RMSubwayAlerts loadBusByRouteWithCompletion:finish];
    } else if (self.transitLine) {
        [RMSubwayAlerts loadByRouteWithCompletion:finish];
    } else {
        [RMSubwayAlerts loadForStation:self.station completion:finish];
    }
}

- (void)refreshTimerDidFire:(NSTimer *)timer
{
    [self refreshAlerts];
}

- (void)setDisplayedAlerts:(NSArray *)alerts
{
    if (self.alerts == alerts || [self.alerts isEqualToArray:alerts]) {
        return;
    }
    self.alerts = alerts;
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.dateStyle = NSDateFormatterMediumStyle;
    formatter.timeStyle = NSDateFormatterShortStyle;
    formatter.timeZone = [NSTimeZone timeZoneWithName:@"America/New_York"];
    NSDictionary *headline = RMAlertTextAttributes([UIFont boldSystemFontOfSize:16.0], [UIColor blackColor]);
    NSDictionary *metadata = RMAlertTextAttributes([UIFont systemFontOfSize:13.0], [UIColor darkGrayColor]);
    NSDictionary *body = RMAlertTextAttributes([UIFont systemFontOfSize:15.0], [UIColor blackColor]);
    NSMutableArray *layouts = [NSMutableArray arrayWithCapacity:alerts.count];
    for (RMSubwayAlert *alert in alerts) {
        NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:@""];
        NSMutableString *spoken = [NSMutableString string];
        RMAppendAlertText(text, spoken, alert.headline, headline);
        NSString *posted = @"Posting time unavailable";
        if (alert.postedAt > 0) {
            NSString *date = [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:alert.postedAt]];
            posted = [NSString stringWithFormat:@"Posted %@ ET", date];
        }
        NSMutableArray *times = [NSMutableArray arrayWithObject:posted];
        if (alert.updatedAt > 0 && (alert.postedAt <= 0 || alert.updatedAt - alert.postedAt >= 60.0)) {
            NSString *date = [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:alert.updatedAt]];
            [times addObject:[NSString stringWithFormat:@"Updated %@ ET", date]];
        }
        if (alert.schedule.length) {
            [times addObject:alert.schedule];
        }
        RMAppendAlertText(text, spoken, [@"\n" stringByAppendingString:[times componentsJoinedByString:@"\n"]], metadata);
        if (alert.details.length && ![alert.details isEqualToString:alert.headline]) {
            RMAppendAlertText(text, spoken, [@"\n\n" stringByAppendingString:alert.details], body);
        }
        [layouts addObject:[[RMAlertTextLayout alloc] initWithText:text spokenText:spoken]];
    }
    self.textLayouts = layouts;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return MAX(1, self.alerts.count);
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    if (!self.alerts.count) {
        return nil;
    }
    RMSubwayAlert *alert = [self.alerts objectAtIndex:section];
    return alert.category.length ? alert.category : @"Service Alert";
}

- (CGFloat)textWidthForTableView:(UITableView *)tableView
{
    // Account for the iOS 6 grouped table margins, cell padding and border.
    CGFloat width = tableView.bounds.size.width;
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
        return MAX(1.0, MIN(720.0, floor(width * 0.80) - 2.0 * RMAlertInset));
    }
    return MAX(1.0, width - 42.0);
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    CGFloat width = self.tableView.bounds.size.width;
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad && width > 0.0 &&
        width != self.previousTableWidth) {
        self.previousTableWidth = width;
        [self.tableView reloadData];
    }
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (!self.alerts.count) {
        return tableView.rowHeight;
    }
    RMAlertTextLayout *layout = [self.textLayouts objectAtIndex:indexPath.section];
    return MAX(44.0, [layout heightAtWidth:[self textWidthForTableView:tableView]] + 2.0 * RMAlertInset);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (!self.alerts.count) {
        static NSString *const statusIdentifier = @"AlertStatus";
        UITableViewCell *status = [tableView dequeueReusableCellWithIdentifier:statusIdentifier];
        if (!status) {
            status = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:statusIdentifier];
            status.selectionStyle = UITableViewCellSelectionStyleNone;
            status.textLabel.font = [UIFont systemFontOfSize:15.0];
            status.textLabel.textColor = [UIColor darkGrayColor];
            status.textLabel.numberOfLines = 2;
        }
        status.textLabel.text = self.statusText;
        return status;
    }
    static NSString *const identifier = @"AlertText";
    RMAlertTextCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[RMAlertTextCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
    }
    RMAlertTextLayout *layout = [self.textLayouts objectAtIndex:indexPath.section];
    cell.textWidth = [self textWidthForTableView:tableView];
    cell.alertTextView.layout = layout;
    cell.accessibilityLabel = layout.spokenText;
    [cell.alertTextView setNeedsDisplay];
    [cell setNeedsLayout];
    return cell;
}

@end
