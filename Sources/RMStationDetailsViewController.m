#import "RMRouteFavorites.h"
#import "RMStationDetailsViewController.h"
#import "RMLiveSubwayFeed.h"
#import "RMRouteBulletsView.h"
#import "RMSubwayAlerts.h"
#import "RMSubwayAlertViewController.h"
#import "RMSubwayJourneyViewController.h"
#import "RMSubwayStation.h"
#include <float.h>

static const NSTimeInterval RMRefreshInterval = 30.0;
static const NSUInteger RMMaxArrivalsPerDirection = 8;
static const CGFloat RMStationRouteTapSize = 44.0;
static const CGFloat RMStationRoutePitch = 28.0;

static UIImage *RMRouteWarningImage(void)
{
    static UIImage *image;
    if (!image) {
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(11.0, 11.0), NO, 0.0);
        CGContextScaleCTM(UIGraphicsGetCurrentContext(), 11.0 / 15.0, 11.0 / 15.0);
        UIBezierPath *triangle = [UIBezierPath bezierPath];
        [triangle moveToPoint:CGPointMake(7.5, 1.0)];
        [triangle addLineToPoint:CGPointMake(14.3, 13.4)];
        [triangle addLineToPoint:CGPointMake(0.7, 13.4)];
        [triangle closePath];
        [[UIColor colorWithRed:1.0 green:0.79 blue:0.24 alpha:1.0] setFill];
        [triangle fill];
        [[UIColor colorWithRed:0.43 green:0.27 blue:0.05 alpha:1.0] setStroke];
        triangle.lineJoinStyle = kCGLineJoinRound;
        [triangle stroke];
        [[UIColor colorWithWhite:0.16 alpha:1.0] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(6.8, 5.1, 1.4, 4.0) cornerRadius:0.7] fill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(6.8, 10.1, 1.4, 1.4)] fill];
        image = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
    }
    return image;
}

@interface RMStationLinesView : UIView

- (instancetype)initWithLines:(NSArray *)lines target:(id)target action:(SEL)action;
- (void)updateAlerts:(NSDictionary *)alertsByLine;

@end

@implementation RMStationLinesView {
    NSArray *_lines;
    NSArray *_bullets;
    NSArray *_buttons;
}

- (instancetype)initWithLines:(NSArray *)lines target:(id)target action:(SEL)action
{
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _lines = [lines copy];
        NSMutableArray *bullets = [NSMutableArray arrayWithCapacity:lines.count];
        NSMutableArray *buttons = [NSMutableArray arrayWithCapacity:lines.count];
        for (NSString *line in lines) {
            UIImageView *bullet = [[UIImageView alloc] initWithImage:RMRouteBulletImage(line)];
            [self addSubview:bullet];
            [bullets addObject:bullet];

            UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
            button.tag = buttons.count;
            button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
            button.contentVerticalAlignment = UIControlContentVerticalAlignmentTop;
            button.contentEdgeInsets = UIEdgeInsetsMake(8.0, 0.0, 0.0, 7.0);
            button.accessibilityLabel = [NSString stringWithFormat:@"%@ line", line];
            button.accessibilityHint = @"Opens service alerts for this line.";
            [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
            [self addSubview:button];
            [buttons addObject:button];
        }
        _bullets = bullets;
        _buttons = buttons;
    }
    return self;
}

- (void)updateAlerts:(NSDictionary *)alertsByLine
{
    for (NSUInteger index = 0; index < _lines.count; index++) {
        BOOL showsAlert = [alertsByLine objectForKey:[_lines objectAtIndex:index]] != nil;
        UIButton *button = [_buttons objectAtIndex:index];
        [button setImage:showsAlert ? RMRouteWarningImage() : nil forState:UIControlStateNormal];
        button.accessibilityValue = showsAlert ? @"Service alerts" : nil;
    }
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat halfTarget = RMStationRouteTapSize / 2.0;
    CGFloat pitch = RMStationRoutePitch;
    if (_lines.count > 1) {
        pitch = MIN(pitch, floor((self.bounds.size.width - RMStationRouteTapSize) / (_lines.count - 1)));
    }
    CGFloat centerY = floor(self.bounds.size.height / 2.0);
    for (NSUInteger index = 0; index < _lines.count; index++) {
        CGFloat centerX = halfTarget + index * pitch;
        UIImageView *bullet = [_bullets objectAtIndex:index];
        bullet.frame = CGRectMake(centerX - RMRouteBulletSize / 2.0, centerY - RMRouteBulletSize / 2.0,
                                  RMRouteBulletSize, RMRouteBulletSize);
        UIButton *button = [_buttons objectAtIndex:index];
        button.frame = CGRectMake(centerX - halfTarget, centerY - halfTarget,
                                  RMStationRouteTapSize, RMStationRouteTapSize);
    }
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event
{
    if (![self pointInside:point withEvent:event]) {
        return nil;
    }
    // The tap targets overlap in a compact row. Give the badge priority, then use the nearest route.
    UIButton *nearest = nil;
    CGFloat distance = CGFLOAT_MAX;
    for (UIButton *button in _buttons) {
        if (button.currentImage && CGRectContainsPoint([self convertRect:button.imageView.frame fromView:button], point)) {
            return button;
        }
        CGFloat offset = fabs(point.x - button.center.x);
        if (offset < distance) {
            nearest = button;
            distance = offset;
        }
    }
    return nearest && CGRectContainsPoint(nearest.frame, point) ? nearest : nil;
}

@end

@interface RMStationLinesCell : UITableViewCell
@property (nonatomic, strong) RMStationLinesView *linesView;
@end

@implementation RMStationLinesCell
@end

static NSUInteger RMWholeArrivalMinutes(NSTimeInterval time, NSTimeInterval now)
{
    return (NSUInteger)floor(MAX(0.0, time - now) / 60.0);
}

@interface RMArrivalCell : UITableViewCell
@end

@implementation RMArrivalCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier
{
    self = [super initWithStyle:style reuseIdentifier:identifier];
    if (self) {
        self.textLabel.font = [UIFont boldSystemFontOfSize:16.0];
        self.textLabel.adjustsFontSizeToFitWidth = YES;
        if (RMUsesIOS6UIKit()) {
            // The OS check guards this iOS 6 UILabel property.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunguarded-availability"
            self.textLabel.minimumScaleFactor = 0.78;
#pragma clang diagnostic pop
        } else {
            self.textLabel.minimumFontSize = self.textLabel.font.pointSize * 0.78;
        }
        self.detailTextLabel.font = [UIFont boldSystemFontOfSize:20.0];
        self.detailTextLabel.textAlignment = UITextAlignmentRight;
    }
    return self;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGSize size = self.contentView.bounds.size;
    CGFloat inset = 10.0;
    CGFloat destinationX = inset + RMRouteBulletSize + 8.0;
    CGFloat countdownWidth = 64.0;
    CGFloat countdownX = size.width - inset - countdownWidth;
    self.imageView.frame = CGRectMake(inset, floor((size.height - RMRouteBulletSize) / 2.0),
                                      RMRouteBulletSize, RMRouteBulletSize);
    self.textLabel.frame = CGRectMake(destinationX, 0.0, MAX(0.0, countdownX - destinationX - 6.0), size.height);
    self.detailTextLabel.frame = CGRectMake(countdownX, 0.0, countdownWidth, size.height);
}

@end

@interface RMStationDetailsViewController ()

@property (nonatomic, strong) RMSubwayStation *station;
@property (nonatomic, strong) NSTimer *arrivalTimer;
@property (nonatomic) BOOL showingArrivals;
@property (nonatomic, strong) NSMutableDictionary *feeds;
@property (nonatomic, strong) NSMutableSet *failedFeeds;
@property (nonatomic, copy) NSArray *arrivalGroups;
@property (nonatomic, copy) NSString *feedStatus;
@property (nonatomic, copy) NSDictionary *alertsByLine;
@property (nonatomic, weak) RMStationLinesView *linesView;
@property (nonatomic) BOOL loadingAlerts;
@property (nonatomic) NSTimeInterval nextRefresh;
@property (nonatomic) NSTimeInterval nextDisplayChange;
@property (nonatomic) NSUInteger pendingRequests;
@property (nonatomic) NSUInteger requestGeneration;

@end

@implementation RMStationDetailsViewController

- (instancetype)initWithStation:(RMSubwayStation *)station
{
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        self.station = station;
        self.title = station.title;
        self.feeds = [NSMutableDictionary dictionary];
        self.failedFeeds = [NSMutableSet set];
        self.feedStatus = @"Loading live arrivals…";
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:RMFavoriteBarImage(NO)
        style:UIBarButtonItemStyleBordered target:self action:@selector(toggleFavoriteStation)];
    [self updateFavoriteStationButton];
    self.navigationItem.rightBarButtonItem.width = 24.0;
    [self setManualRefreshAction:@selector(refreshArrivals) enabled:YES];
}

- (void)updateFavoriteStationButton
{
    BOOL saved = [RMFavoriteSubwayStations() containsObject:self.station.complexID];
    self.navigationItem.rightBarButtonItem.image = RMFavoriteBarImage(saved);
    self.navigationItem.rightBarButtonItem.accessibilityLabel = saved ? @"Remove favorite station" : @"Favorite this station";
}

- (void)toggleFavoriteStation
{
    RMToggleFavoriteSubwayStation(self.station.complexID);
    [self updateFavoriteStationButton];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    self.navigationItem.backBarButtonItem = nil;
    self.showingArrivals = YES;
    [self refreshArrivals];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    self.showingArrivals = NO;
    [self.arrivalTimer invalidate];
    self.arrivalTimer = nil;
    self.requestGeneration++;
    self.pendingRequests = 0;
    [self endManualRefresh];
}

- (void)refreshArrivals
{
    if (self.pendingRequests) {
        return;
    }
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    self.nextRefresh = now + RMRefreshInterval;
    self.pendingRequests = self.station.feedNames.count;
    NSUInteger generation = ++self.requestGeneration;
    __weak RMStationDetailsViewController *controller = self;
    if (!self.loadingAlerts) {
        self.loadingAlerts = YES;
        [RMSubwayAlerts loadForStation:self.station completion:^(NSDictionary *alertsByLine) {
            RMStationDetailsViewController *current = controller;
            current.loadingAlerts = NO;
            if (!current.showingArrivals) {
                return;
            }
            current.alertsByLine = alertsByLine;
            [current.linesView updateAlerts:alertsByLine];
        }];
    }
    for (NSString *name in self.station.feedNames) {
        [RMLiveSubwayFeed loadFeedNamed:name station:self.station completion:^(RMLiveSubwayFeed *feed) {
            RMStationDetailsViewController *current = controller;
            if (!current || current.requestGeneration != generation) {
                return;
            }
            RMLiveSubwayFeed *previous = [current.feeds objectForKey:name];
            if (!feed || feed.timestamp < previous.timestamp) {
                [current.failedFeeds addObject:name];
            } else {
                [current.failedFeeds removeObject:name];
                if (feed.timestamp != previous.timestamp) {
                    [current.feeds setObject:feed forKey:name];
                }
            }
            current.pendingRequests--;
            if (!current.pendingRequests) {
                [current endManualRefresh];
            }
            NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
            [current rebuildArrivalGroupsAt:now];
            [current refreshVisibleArrivalLabelsAt:now];
        }];
    }
    [self rebuildArrivalGroupsAt:now];
    [self refreshVisibleArrivalLabelsAt:now];
}

- (void)rebuildArrivalGroupsAt:(NSTimeInterval)now
{
    NSMutableArray *groups = [NSMutableArray arrayWithCapacity:self.station.directionTitles.count];
    for (NSUInteger index = 0; index < self.station.directionTitles.count; index++) {
        [groups addObject:[NSMutableArray array]];
    }
    self.nextDisplayChange = DBL_MAX;
    NSUInteger availableFeeds = 0;
    for (RMLiveSubwayFeed *feed in [self.feeds allValues]) {
        if (feed.expiresAt <= now) {
            continue;
        }
        availableFeeds++;
        self.nextDisplayChange = MIN(self.nextDisplayChange, feed.expiresAt);
        for (RMSubwayArrival *arrival in feed.arrivals) {
            NSTimeInterval expires = arrival.time + RMLiveArrivalGrace;
            if (expires > now) {
                [[groups objectAtIndex:arrival.direction] addObject:arrival];
                self.nextDisplayChange = MIN(self.nextDisplayChange, expires);
            }
        }
    }
    if (availableFeeds) {
        for (NSMutableArray *group in groups) {
            [group sortUsingComparator:^NSComparisonResult(RMSubwayArrival *first, RMSubwayArrival *second) {
                if (first.time != second.time) {
                    return first.time < second.time ? NSOrderedAscending : NSOrderedDescending;
                }
                NSComparisonResult lineOrder = [first.line compare:second.line];
                return lineOrder == NSOrderedSame ? [first.destination compare:second.destination] : lineOrder;
            }];
            if (group.count > RMMaxArrivalsPerDirection) {
                [group removeObjectsInRange:NSMakeRange(RMMaxArrivalsPerDirection, group.count - RMMaxArrivalsPerDirection)];
            }
        }
    } else {
        [groups removeAllObjects];
    }

    NSString *status;
    if (availableFeeds == self.station.feedNames.count && !self.failedFeeds.count) {
        status = @"Live arrivals";
    } else if (availableFeeds) {
        status = self.pendingRequests && !self.failedFeeds.count ? @"Loading more live arrivals…"
                                                                 : @"Some live arrivals unavailable";
    } else {
        if (self.pendingRequests) {
            status = @"Loading live arrivals…";
        } else {
            status = @"Live arrivals unavailable. Pull to retry.";
        }
    }
    if (![self.arrivalGroups isEqualToArray:groups] || ![self.feedStatus isEqualToString:status]) {
        self.arrivalGroups = groups;
        self.feedStatus = status;
        [self.tableView reloadData];
    }
}

- (RMSubwayArrival *)arrivalAtIndexPath:(NSIndexPath *)indexPath
{
    NSArray *arrivals = [self.arrivalGroups objectAtIndex:indexPath.section - 1];
    return arrivals.count ? [arrivals objectAtIndex:indexPath.row] : nil;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return 1 + self.arrivalGroups.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return section == 0 ? 1 : MAX(1, [[self.arrivalGroups objectAtIndex:section - 1] count]);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    return section == 0 ? @"Lines" : [self.station.directionTitles objectAtIndex:section - 1];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    return section == 0 ? self.feedStatus : nil;
}

- (void)showAlertsForLine:(UIButton *)button
{
    NSString *line = [self.station.lines objectAtIndex:button.tag];
    NSArray *alerts = [self.alertsByLine objectForKey:line];
    if (self.navigationController.topViewController == self) {
        self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Station"
            style:UIBarButtonItemStylePlain target:nil action:NULL];
        RMSubwayAlertViewController *details = [[RMSubwayAlertViewController alloc] initWithLine:line
            station:self.station alerts:alerts];
        [self.navigationController pushViewController:details animated:YES];
    }
}

- (UITableViewCell *)linesCellInTableView:(UITableView *)tableView
{
    static NSString *const identifier = @"Lines";
    RMStationLinesCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[RMStationLinesCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.isAccessibilityElement = NO;
        RMStationLinesView *linesView = [[RMStationLinesView alloc] initWithLines:self.station.lines
            target:self action:@selector(showAlertsForLine:)];
        cell.linesView = linesView;
        linesView.frame = cell.contentView.bounds;
        linesView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [cell.contentView addSubview:linesView];
    }
    self.linesView = cell.linesView;
    [self.linesView updateAlerts:self.alertsByLine];
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.section == 0) {
        return [self linesCellInTableView:tableView];
    }

    RMSubwayArrival *arrival = [self arrivalAtIndexPath:indexPath];
    if (!arrival) {
        static NSString *const identifier = @"NoArrivals";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
            cell.textLabel.text = @"No arrivals reported";
            cell.textLabel.textColor = [UIColor darkGrayColor];
            cell.textLabel.font = [UIFont systemFontOfSize:15.0];
        }
        return cell;
    }
    static NSString *const identifier = @"Arrival";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[RMArrivalCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:identifier];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    cell.imageView.image = RMRouteBulletImage(arrival.line);
    NSString *base = RMSubwayBaseLine(arrival.line);
    BOOL express = ![base isEqualToString:arrival.line];
    cell.textLabel.text = express ? [NSString stringWithFormat:@"Express · %@", arrival.destination] : arrival.destination;
    cell.accessibilityLabel = [NSString stringWithFormat:@"%@ %@train, %@", base, express ? @"express " : @"", arrival.destination];
    [self updateCountdownForArrival:arrival cell:cell now:[[NSDate date] timeIntervalSince1970]];
    return cell;
}

- (NSIndexPath *)tableView:(UITableView *)tableView willSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    return indexPath.section > 0 && [self arrivalAtIndexPath:indexPath] ? indexPath : nil;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    RMSubwayArrival *arrival = [self arrivalAtIndexPath:indexPath];
    if (arrival && self.navigationController.topViewController == self) {
        RMSubwayJourneyViewController *journey = [[RMSubwayJourneyViewController alloc] initWithArrival:arrival];
        [self.navigationController pushViewController:journey animated:YES];
    }
}

- (void)updateCountdownForArrival:(RMSubwayArrival *)arrival cell:(UITableViewCell *)cell now:(NSTimeInterval)now
{
    NSUInteger minutes = RMWholeArrivalMinutes(arrival.time, now);
    NSString *text = minutes ? [NSString stringWithFormat:@"%lu min", (unsigned long)minutes] : @"Due";
    if (![cell.detailTextLabel.text isEqualToString:text]) {
        cell.detailTextLabel.text = text;
        cell.detailTextLabel.textColor = minutes ? [UIColor colorWithRed:0.16 green:0.26 blue:0.43 alpha:1.0]
                                                  : [UIColor colorWithRed:0.13 green:0.39 blue:0.22 alpha:1.0];
        cell.accessibilityValue = text;
    }
}

- (void)arrivalTimerFired:(NSTimer *)timer
{
    self.arrivalTimer = nil;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (now >= self.nextRefresh && !self.pendingRequests) {
        [self refreshArrivals];
        return;
    }
    if (now >= self.nextDisplayChange) {
        [self rebuildArrivalGroupsAt:now];
    }
    [self refreshVisibleArrivalLabelsAt:now];
}

- (void)refreshVisibleArrivalLabelsAt:(NSTimeInterval)now
{
    for (NSIndexPath *indexPath in self.tableView.indexPathsForVisibleRows) {
        if (indexPath.section > 0) {
            RMSubwayArrival *arrival = [self arrivalAtIndexPath:indexPath];
            if (arrival) {
                UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];
                [self updateCountdownForArrival:arrival cell:cell now:now];
            }
        }
    }
    [self.arrivalTimer invalidate];
    self.arrivalTimer = nil;
    if (!self.showingArrivals) {
        return;
    }
    NSTimeInterval next = self.pendingRequests ? self.nextDisplayChange
                                               : MIN(self.nextDisplayChange, self.nextRefresh);
    for (NSArray *group in self.arrivalGroups) {
        for (RMSubwayArrival *arrival in group) {
            NSUInteger minutes = RMWholeArrivalMinutes(arrival.time, now);
            if (minutes) {
                next = MIN(next, arrival.time - minutes * 60.0 + 0.05);
            }
        }
    }
    if (next < DBL_MAX) {
        self.arrivalTimer = [NSTimer timerWithTimeInterval:MAX(0.05, next - now)
                                                  target:self selector:@selector(arrivalTimerFired:)
                                                userInfo:nil repeats:NO];
        [[NSRunLoop mainRunLoop] addTimer:self.arrivalTimer forMode:NSRunLoopCommonModes];
    }

}

@end
