#import "RMBusNearbyPanel.h"
#import "RMBusRoutes.h"
#import "RMBusTime.h"
#import "RMRouteFavorites.h"
#import "RMMapDrawer.h"
#import "RMPlatformUI.h"

enum { RMBusPreviewCount = 9, RMBusPreviewRequestsPerMinute = 9 };

@interface RMBusPreview : NSObject
@property (nonatomic, strong) RMBusMapStop *stop;
@property (nonatomic, copy) NSDictionary *direction;
@property (nonatomic, copy) NSString *key;
@end

@implementation RMBusPreview
@end

@interface RMBusPredictionSnapshot : NSObject
@property (nonatomic, copy) NSArray *arrivals;
@property (nonatomic) NSTimeInterval timestamp;
@property (nonatomic) RMBusTimeResult result;
@end

@implementation RMBusPredictionSnapshot
@end

@interface RMBusNearbyPanel () <UITableViewDataSource, UITableViewDelegate, UIGestureRecognizerDelegate>
@property (nonatomic) RMPanelPosition position;
@property (nonatomic, readwrite, getter=isResizing) BOOL resizing;
@property (nonatomic) CGFloat dragStartHeight;
@property (nonatomic) CGFloat availableHeight;
@property (nonatomic, strong) UIToolbar *toolbar;
@property (nonatomic, strong) UIView *grip;
@property (nonatomic, strong) UIBarButtonItem *toggleButton;
@property (nonatomic, strong) UIBarButtonItem *favoriteButton;
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, copy) NSArray *previews;
@property (nonatomic, strong) NSCache *predictions;
@property (nonatomic, strong) NSMutableArray *requestTimes;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic) CLLocationCoordinate2D coordinate;
@property (nonatomic) BOOL hasCoordinate;
@property (nonatomic) BOOL loading;
@end

@implementation RMBusNearbyPanel

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.clipsToBounds = YES;
        self.position = RMPanelPositionPartial;
        self.predictions = [[NSCache alloc] init];
        self.predictions.countLimit = 21;
        self.requestTimes = [NSMutableArray array];
        self.toolbar = [[UIToolbar alloc] initWithFrame:CGRectZero];
        UILabel *heading = [[UILabel alloc] initWithFrame:CGRectMake(0.0, 0.0, 132.0, RMPanelHeaderHeight)];
        heading.text = @"Nearby Arrivals";
        heading.backgroundColor = [UIColor clearColor];
        heading.textColor = [UIColor whiteColor];
        heading.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.55];
        heading.shadowOffset = CGSizeMake(0.0, -1.0);
        heading.font = [UIFont boldSystemFontOfSize:16.0];
        RMStyleMapDrawerBar(self.toolbar, heading);
        UIBarButtonItem *title = [[UIBarButtonItem alloc] initWithCustomView:heading];
        UIBarButtonItem *space = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:NULL];
        self.toggleButton = [[UIBarButtonItem alloc] initWithTitle:@"Expand" style:UIBarButtonItemStyleBordered
            target:self action:@selector(togglePanel)];
        self.toggleButton.width = 76.0;
        self.favoriteButton = [[UIBarButtonItem alloc] initWithTitle:@"☆" style:UIBarButtonItemStyleBordered
            target:self action:@selector(toggleFocusedFavorite)];
        self.favoriteButton.width = 36.0;
        self.toolbar.items = @[title, space, self.toggleButton];
        [self addSubview:self.toolbar];
        self.grip = RMPanelGrabHandle();
        [self.toolbar addSubview:self.grip];
        UIPanGestureRecognizer *drag = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragPanel:)];
        drag.delegate = self;
        [self.toolbar addGestureRecognizer:drag];
        [self updateToggleButton];

        self.table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
        self.table.rowHeight = RMMapDrawerRowHeight;
        self.table.dataSource = self;
        self.table.delegate = self;
        self.table.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
        [self addSubview:self.table];
    }
    return self;
}

- (void)setFocusedRoute:(RMBusRoute *)focusedRoute
{
    if (_focusedRoute != focusedRoute) {
        _focusedRoute = focusedRoute;
        NSMutableArray *items = [self.toolbar.items mutableCopy];
        [items removeObjectIdenticalTo:self.favoriteButton];
        if (focusedRoute) {
            [items insertObject:self.favoriteButton atIndex:items.count - 1];
        }
        self.toolbar.items = items;
        [self updateFocusedFavorite];
    }
}

- (void)updateFocusedFavorite
{
    if (self.focusedRoute) {
        BOOL favorite = [RMFavoriteRoutes() containsObject:RMBusFavoriteID(self.focusedRoute.routeID)];
        self.favoriteButton.title = favorite ? @"★" : @"☆";
        NSString *format = favorite ? @"Remove %@ from Favorites" : @"Add %@ to Favorites";
        self.favoriteButton.accessibilityLabel = [NSString stringWithFormat:format, self.focusedRoute.code];
    }
}

- (void)toggleFocusedFavorite
{
    if (self.focusedRoute) {
        RMToggleFavoriteRoute(RMBusFavoriteID(self.focusedRoute.routeID));
        [self updateFocusedFavorite];
        if (self.hasCoordinate) {
            [self showNearCoordinate:self.coordinate];
        }
    }
}

- (void)dealloc
{
    _table.dataSource = nil;
    _table.delegate = nil;
    [_timer invalidate];
}

- (CGFloat)layoutInContainerSize:(CGSize)size
{
    self.availableHeight = size.height;
    CGFloat height = RMPanelHeight(self.position, size.height);
    CGFloat maximum = RMPanelHeight(RMPanelPositionFull, size.height);
    self.frame = CGRectMake(0.0, size.height - height, size.width, maximum);
    self.toolbar.frame = CGRectMake(0.0, 0.0, size.width, RMPanelHeaderHeight);
    self.grip.center = CGPointMake(size.width / 2.0, RMPanelHeaderHeight / 2.0);
    [self setTableViewportHeight:height];
    return height;
}

- (void)setTableViewportHeight:(CGFloat)height
{
    self.table.frame = CGRectMake(0.0, RMPanelHeaderHeight, self.bounds.size.width,
                                 MAX(0.0, height - RMPanelHeaderHeight));
}

- (BOOL)isCollapsed
{
    return self.position == RMPanelPositionCollapsed;
}

- (void)updateToggleButton
{
    self.toggleButton.title = RMPanelButtonTitle(self.position);
    self.toggleButton.accessibilityLabel = self.position == RMPanelPositionFull
        ? @"Collapse nearby arrivals" : @"Expand nearby arrivals";
    self.toggleButton.accessibilityValue = [@[@"Collapsed", @"Partially expanded", @"Expanded",
                                             @"Full view"] objectAtIndex:self.position];
}

- (void)moveToHeight:(CGFloat)height
{
    CGRect frame = self.frame;
    frame.origin.y = self.availableHeight - height;
    self.frame = frame;
    if (self.heightChanged) {
        self.heightChanged(height, NO);
    }
}

- (void)beginResize
{
    self.resizing = YES;
    self.table.scrollEnabled = NO;
    [self setTableViewportHeight:RMPanelHeight(RMPanelPositionFull, self.availableHeight)];
}

- (void)snapToPosition:(RMPanelPosition)position
{
    BOOL wasCollapsed = [self isCollapsed];
    self.position = position;
    [self updateToggleButton];
    CGFloat height = RMPanelHeight(position, self.availableHeight);
    [UIView animateWithDuration:0.18 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        [self moveToHeight:height];
    } completion:^(BOOL finished) {
        CGFloat finalHeight = RMPanelHeight(self.position, self.availableHeight);
        if (!finished) {
            [self moveToHeight:finalHeight];
        }
        self.resizing = NO;
        [self setTableViewportHeight:finalHeight];
        if (position == RMPanelPositionCollapsed) {
            [self.table setContentOffset:CGPointZero animated:NO];
        }
        self.table.scrollEnabled = position != RMPanelPositionCollapsed;
        if (self.heightChanged) {
            self.heightChanged(finalHeight, YES);
        }
        [self updateTimer];
        if (wasCollapsed && ![self isCollapsed] && self.hasCoordinate) {
            [self showNearCoordinate:self.coordinate];
        }
        [self.table layoutIfNeeded];
        [self updateVisibleCountdowns];
        [self requestNextPreview];
    }];
}

- (void)togglePanel
{
    if (!self.resizing) {
        [self beginResize];
        [self snapToPosition:self.position == RMPanelPositionFull ? RMPanelPositionCollapsed : self.position + 1];
    }
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture
{
    CGPoint velocity = [(UIPanGestureRecognizer *)gesture velocityInView:self.superview];
    return !self.resizing && fabs(velocity.y) > fabs(velocity.x);
}

- (void)dragPanel:(UIPanGestureRecognizer *)drag
{
    UIView *container = self.superview;
    if (drag.state == UIGestureRecognizerStateBegan) {
        self.dragStartHeight = self.availableHeight - self.frame.origin.y;
        [drag setTranslation:CGPointZero inView:container];
        [self beginResize];
    } else if (drag.state == UIGestureRecognizerStateChanged || drag.state == UIGestureRecognizerStateEnded) {
        CGFloat height = RMDraggedPanelHeight(self.dragStartHeight, [drag translationInView:container].y,
                                              self.availableHeight);
        [self moveToHeight:height];
        if (drag.state == UIGestureRecognizerStateEnded) {
            CGFloat velocity = [drag velocityInView:container].y;
            RMPanelPosition nearest = RMClosestPanelPosition(height, velocity, self.availableHeight, self.position);
            [self snapToPosition:nearest];
        }
    } else if (self.resizing && (drag.state == UIGestureRecognizerStateCancelled ||
                                  drag.state == UIGestureRecognizerStateFailed)) {
        [self snapToPosition:self.position];
    }
}

- (void)setActive:(BOOL)active
{
    if (_active != active) {
        _active = active;
        [self updateTimer];
        if (active && self.hasCoordinate) {
            [self showNearCoordinate:self.coordinate];
        }
    }
}

- (void)setMapMoving:(BOOL)mapMoving
{
    _mapMoving = mapMoving;
    if (mapMoving) {
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refreshAfterMapSettles:) object:nil];
    }
}

- (void)updateTimer
{
    BOOL visible = self.active && ![self isCollapsed];
    if (!visible) {
        [self.timer invalidate];
        self.timer = nil;
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refreshAfterMapSettles:) object:nil];
    } else if (!self.timer) {
        self.timer = [NSTimer scheduledTimerWithTimeInterval:5.0 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    }
}

- (void)showNearCoordinate:(CLLocationCoordinate2D)coordinate
{
    [self updateFocusedFavorite];
    self.coordinate = coordinate;
    self.hasCoordinate = YES;
    if (!self.active || [self isCollapsed]) {
        return;
    }

    MKMapPoint center = MKMapPointForCoordinate(coordinate);
    const double distance = 700.0;
    double radius = distance * MKMapPointsPerMeterAtLatitude(coordinate.latitude);
    NSArray *favoriteStops = RMBusFavoriteStops();
    NSMutableSet *stopIDs = [NSMutableSet set];
    for (NSDictionary *entry in favoriteStops) {
        [stopIDs addObject:@([[entry objectForKey:@"stop"] integerValue])];
    }
    NSArray *stops = RMBusNearbyStopsIncluding(
        MKMapRectMake(center.x - radius, center.y - radius, 2.0 * radius, 2.0 * radius), stopIDs);
    NSMutableArray *saved = [NSMutableArray array];
    NSMutableArray *services = [NSMutableArray array];
    NSMutableArray *repeatServices = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSUInteger stopCount = 0;
    for (RMBusMapStop *stop in stops) {
        if (MKMetersBetweenMapPoints(center, MKMapPointForCoordinate(stop.coordinate)) > distance) {
            continue;
        }
        BOOL ordinaryCandidate = stopCount++ < 18;
        if (!ordinaryCandidate && ![stopIDs containsObject:@([[stop.stop objectAtIndex:0] integerValue])]) {
            continue;
        }
        for (NSDictionary *direction in [stop routeDirections]) {
            RMBusRoute *route = [direction objectForKey:@"route"];
            NSString *service = [NSString stringWithFormat:@"%@/%@", route.routeID, [direction objectForKey:@"direction"]];
            RMBusPreview *preview = [[RMBusPreview alloc] init];
            preview.stop = stop;
            preview.direction = direction;
            preview.key = [NSString stringWithFormat:@"%@/%@", [stop.stop objectAtIndex:0], service];
            if (RMBusFavoriteStopIndex(favoriteStops, route.routeID, [stop.stop objectAtIndex:0], [direction objectForKey:@"direction"]) != NSNotFound) {
                [saved addObject:preview];
            }
            if (!ordinaryCandidate) {
                continue;
            }
            BOOL repeat = [seen containsObject:service];
            [seen addObject:service];
            NSMutableArray *section = repeat ? repeatServices : services;
            [section addObject:preview];
        }
    }
    NSMutableArray *previews = [NSMutableArray arrayWithCapacity:RMBusPreviewCount];
    NSMutableArray *sameStop = [NSMutableArray array];
    NSMutableSet *represented = [NSMutableSet set];
    NSUInteger compactRows = (NSUInteger)((RMPanelHeight(RMPanelPositionPartial, self.availableHeight) -
        MIN(RMPanelHeaderHeight, self.availableHeight)) / RMMapDrawerRowHeight);
    for (RMBusPreview *preview in services) {
        if (previews.count == RMBusPreviewCount) {
            break;
        }
        NSString *stopID = [preview.stop.stop objectAtIndex:0];
        if (previews.count < compactRows || ![represented containsObject:stopID]) {
            [previews addObject:preview];
            [represented addObject:stopID];
        } else {
            [sameStop addObject:preview];
        }
        if (previews.count == RMBusPreviewCount) {
            break;
        }
    }
    if (previews.count < RMBusPreviewCount) {
        for (RMBusPreview *preview in repeatServices) {
            NSString *stopID = [preview.stop.stop objectAtIndex:0];
            if (![represented containsObject:stopID]) {
                [previews addObject:preview];
                [represented addObject:stopID];
            }
            if (previews.count == RMBusPreviewCount) {
                break;
            }
        }
    }
    [previews addObjectsFromArray:[sameStop subarrayWithRange:NSMakeRange(0,
        MIN(sameStop.count, RMBusPreviewCount - previews.count))]];
    // Keep normal selection and tie order when routes are starred. An exact saved stop
    // can be added from outside the sampled rows if there is room or a non-favorite to replace.
    NSSet *routeFavorites = [NSSet setWithArray:RMFavoriteRoutes()];
    NSSet *savedKeys = [NSSet setWithArray:[saved valueForKey:@"key"]];
    NSMutableArray *favorites = [NSMutableArray array];
    NSMutableArray *others = [NSMutableArray array];
    NSMutableSet *includedKeys = [NSMutableSet set];
    for (RMBusPreview *preview in previews) {
        RMBusRoute *route = [preview.direction objectForKey:@"route"];
        BOOL priority = [savedKeys containsObject:preview.key] ||
            [routeFavorites containsObject:RMBusFavoriteID(route.routeID)];
        [(priority ? favorites : others) addObject:preview];
        [includedKeys addObject:preview.key];
    }
    for (RMBusPreview *preview in saved) {
        if (favorites.count >= RMBusPreviewCount) {
            break;
        }
        if (![includedKeys containsObject:preview.key]) {
            [favorites addObject:preview];
        }
    }
    [favorites addObjectsFromArray:[others subarrayWithRange:NSMakeRange(0,
        MIN(others.count, RMBusPreviewCount - favorites.count))]];
    previews = favorites;
    if (![[self.previews valueForKey:@"key"] isEqual:[previews valueForKey:@"key"]]) {
        self.previews = previews;
        [self.table setContentOffset:CGPointZero animated:NO];
        [self.table reloadData];
    } else {
        [self updateVisibleCountdowns];
    }
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(refreshAfterMapSettles:) object:nil];
    [self performSelector:@selector(refreshAfterMapSettles:) withObject:nil afterDelay:0.45];
}

- (void)refreshAfterMapSettles:(id)sender
{
    [self requestNextPreview];
}

- (void)tick:(NSTimer *)timer
{
    [self updateVisibleCountdowns];
    [self requestNextPreview];
}

- (void)requestNextPreview
{
    if (!self.active || [self isCollapsed] || self.mapMoving || self.resizing ||
        self.loading || self.table.dragging || self.table.decelerating) {
        return;
    }
    NSTimeInterval now = [[NSProcessInfo processInfo] systemUptime];
    while (self.requestTimes.count && now - [[self.requestTimes objectAtIndex:0] doubleValue] >= 60.0) {
        [self.requestTimes removeObjectAtIndex:0];
    }
    if (self.requestTimes.count >= RMBusPreviewRequestsPerMinute) {
        return;
    }
    RMBusPreview *preview = nil;
    NSTimeInterval oldest = 0.0;
    for (NSIndexPath *path in [self.table indexPathsForVisibleRows]) {
        if ((NSUInteger)path.row >= self.previews.count) {
            continue;
        }
        RMBusPreview *candidate = [self.previews objectAtIndex:path.row];
        RMBusPredictionSnapshot *snapshot = [self.predictions objectForKey:candidate.key];
        NSTimeInterval age = snapshot ? now - snapshot.timestamp : INFINITY;
        if (age >= 60.0 && age > oldest) {
            preview = candidate;
            oldest = age;
        }
    }
    if (preview) {
        self.loading = YES;
        [self.requestTimes addObject:@(now)];
        RMBusRoute *route = [preview.direction objectForKey:@"route"];
        __weak RMBusNearbyPanel *weakSelf = self;
        RMLoadBusArrivals([preview.stop.stop objectAtIndex:0], route.routeID, [preview.direction objectForKey:@"direction"], ^(RMBusTimeResult result, NSArray *arrivals) {
            RMBusNearbyPanel *panel = weakSelf;
            if (!panel) {
                return;
            }
            RMBusPredictionSnapshot *received = [[RMBusPredictionSnapshot alloc] init];
            received.arrivals = arrivals;
            received.result = result;
            received.timestamp = [[NSProcessInfo processInfo] systemUptime];
            [panel.predictions setObject:received forKey:preview.key];
            panel.loading = NO;
            [panel updateVisibleCountdowns];
            [panel requestNextPreview];
        });
    }
}

- (void)setCountdownForCell:(UITableViewCell *)cell preview:(RMBusPreview *)preview
{
    UILabel *label = (UILabel *)cell.accessoryView;
    RMBusPredictionSnapshot *snapshot = [self.predictions objectForKey:preview.key];
    NSTimeInterval elapsed = [[NSProcessInfo processInfo] systemUptime] - snapshot.timestamp;
    if (!snapshot || elapsed > 80.0) {
        label.text = @"Checking…";
        cell.accessibilityValue = label.text;
        return;
    }
    if (snapshot.result != RMBusTimeAvailable) {
        label.text = @"Unavailable";
        cell.accessibilityValue = label.text;
        return;
    }
    NSUInteger limit = self.position >= RMPanelPositionExpanded ? 3 : 2;
    NSMutableArray *times = [NSMutableArray arrayWithCapacity:limit];
    label.numberOfLines = limit;
    for (RMBusArrival *arrival in snapshot.arrivals) {
        if (arrival.secondsAtReceipt - elapsed < -30.0) {
            continue;
        }
        NSString *time = RMBusArrivalTimeText(arrival, elapsed);
        if (time.length) {
            [times addObject:time];
            if (times.count == limit) {
                break;
            }
        }
    }
    label.text = times.count ? [times componentsJoinedByString:@"\n"] : @"No live buses";
    cell.accessibilityValue = times.count ? [times componentsJoinedByString:@", "] : label.text;
}

- (void)updateVisibleCountdowns
{
    if (self.active && ![self isCollapsed] && !self.resizing && self.previews.count) {
        for (NSIndexPath *path in [self.table indexPathsForVisibleRows]) {
            if ((NSUInteger)path.row < self.previews.count) {
                [self setCountdownForCell:[self.table cellForRowAtIndexPath:path] preview:[self.previews objectAtIndex:path.row]];
            }
        }
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return MAX(1, self.previews.count);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (!self.previews.count) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"NearbyEmpty"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"NearbyEmpty"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.font = [UIFont boldSystemFontOfSize:14.0];
            cell.textLabel.text = @"No stops near this part of the map";
            cell.detailTextLabel.text = @"Pan the map or tap the location arrow.";
        }
        return cell;
    }
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"NearbyBus"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"NearbyBus"];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:14.0];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:11.0];
        cell.detailTextLabel.adjustsFontSizeToFitWidth = YES;
        cell.selectionStyle = UITableViewCellSelectionStyleGray;
        UILabel *countdown = [[UILabel alloc] initWithFrame:CGRectMake(0.0, 0.0, 76.0, 43.0)];
        countdown.font = [UIFont boldSystemFontOfSize:12.0];
        countdown.textAlignment = UITextAlignmentRight;
        countdown.textColor = [UIColor colorWithRed:0.18 green:0.30 blue:0.46 alpha:1.0];
        countdown.backgroundColor = [UIColor clearColor];
        cell.accessoryView = countdown;
    }
    RMBusPreview *preview = [self.previews objectAtIndex:indexPath.row];
    RMBusRoute *route = [preview.direction objectForKey:@"route"];
    cell.imageView.image = RMBusRouteBadgeImage(route);
    cell.textLabel.text = preview.stop.title;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"Toward %@", [preview.direction objectForKey:@"terminal"]];
    cell.accessibilityLabel = [NSString stringWithFormat:@"%@, %@, %@", route.code,
        preview.stop.title, cell.detailTextLabel.text];
    [self setCountdownForCell:cell preview:preview];
    return cell;
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate
{
    if (!decelerate) {
        [self requestNextPreview];
    }
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView
{
    [self requestNextPreview];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ((NSUInteger)indexPath.row < self.previews.count && self.openArrivals) {
        RMBusPreview *preview = [self.previews objectAtIndex:indexPath.row];
        self.openArrivals(preview.stop, preview.direction);
    }
}

@end
