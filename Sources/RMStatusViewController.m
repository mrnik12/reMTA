#import "RMStatusViewController.h"
#import <QuartzCore/QuartzCore.h>
#import "RMBusRoutes.h"
#import "RMRouteBulletsView.h"
#import "RMRouteFavorites.h"
#import "RMSubwayAlerts.h"
#import "RMSubwayAlertViewController.h"
#import "RMTransitMap.h"

typedef NS_ENUM(NSInteger, RMStatusSegment) {
    RMStatusFavorites,
    RMStatusSubway,
    RMStatusBus
};

@interface RMStatusRouteAlertViewController : RMSubwayAlertViewController
@property (nonatomic, copy) NSString *favoriteID;
@end

@implementation RMStatusRouteAlertViewController

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:nil
        style:UIBarButtonItemStyleBordered target:self action:@selector(toggleFavorite)];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self updateFavoriteButton];
}

- (void)updateFavoriteButton
{
    BOOL favorite = [RMFavoriteRoutes() containsObject:self.favoriteID];
    UIBarButtonItem *button = self.navigationItem.rightBarButtonItem;
    button.title = favorite ? @"Unfavorite" : @"Favorite";
    button.accessibilityLabel = favorite ? @"Remove route from favorites" : @"Add route to favorites";
}

- (void)toggleFavorite
{
    RMToggleFavoriteRoute(self.favoriteID);
    [self updateFavoriteButton];
}

@end

@interface RMStatusAlertState : NSObject
@property (nonatomic, copy) NSDictionary *alertsByRoute;
@property (nonatomic) BOOL loading;
@property (nonatomic) BOOL finishedLoading;
@end

@implementation RMStatusAlertState
@end

@interface RMStatusViewController ()
@property (nonatomic, strong) UISegmentedControl *segments;
@property (nonatomic) NSInteger selectedStatusSegment;
@property (nonatomic, copy) NSArray *subwayLines;
@property (nonatomic, copy) NSArray *subwayColorGroups;
@property (nonatomic, copy) NSArray *busRoutes;
@property (nonatomic, strong) RMStatusAlertState *subwayAlerts;
@property (nonatomic, strong) RMStatusAlertState *busAlerts;
@property (nonatomic, strong) NSTimer *refreshTimer;
@end

@implementation RMStatusViewController

- (instancetype)init
{
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        self.title = @"Status";
        self.selectedStatusSegment = RMStatusSubway;
        self.subwayAlerts = [[RMStatusAlertState alloc] init];
        self.busAlerts = [[RMStatusAlertState alloc] init];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.tableView.rowHeight = 48.0;
    self.segments = [[UISegmentedControl alloc] initWithItems:@[@"Favorites", @"Subway", @"Bus"]];
    self.segments.segmentedControlStyle = UISegmentedControlStyleBar;
    if (!RMUsesIOS6UIKit()) {
        self.segments.tintColor = RMBrushedBarButtonTint();
        CALayer *control = self.segments.layer;
        control.shadowColor = [UIColor blackColor].CGColor;
        control.shadowOpacity = 0.16;
        control.shadowOffset = CGSizeMake(0.0, 0.5);
        control.shadowRadius = 0.65;
    }
    self.segments.frame = CGRectMake(0.0, 0.0, 292.0, 30.0);
    self.segments.selectedSegmentIndex = self.selectedStatusSegment;
    [self.segments addTarget:self action:@selector(changeSegment) forControlEvents:UIControlEventValueChanged];
    self.navigationItem.titleView = self.segments;
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self updateVisibleRoutes];
    [self startRefreshing];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    [self stopRefreshing];
}

- (void)changeSegment
{
    self.selectedStatusSegment = self.segments.selectedSegmentIndex;
    [self stopRefreshing];
    [self updateVisibleRoutes];
    [self.tableView setContentOffset:CGPointMake(0.0, -self.tableView.contentInset.top) animated:NO];
    [self startRefreshing];
}

- (void)updateVisibleRoutes
{
    NSArray *lines = @[];
    NSArray *routes = @[];
    switch (self.segments.selectedSegmentIndex) {
        case RMStatusSubway:
            lines = RMTransitLines();
            break;
        case RMStatusFavorites: {
            NSSet *favorites = [NSSet setWithArray:RMFavoriteRoutes()];
            NSMutableArray *savedLines = [NSMutableArray array];
            for (RMTransitLine *line in RMTransitLines()) {
                if ([favorites containsObject:RMSubwayFavoriteID(line.routeID)]) {
                    [savedLines addObject:line];
                }
            }
            lines = savedLines;
            NSMutableArray *savedRoutes = [NSMutableArray array];
            if ([favorites objectsPassingTest:^BOOL(NSString *key, BOOL *stop __unused) {
                return [key hasPrefix:@"bus:"];
            }].count) {
                for (RMBusRoute *route in RMBusRoutes()) {
                    if ([favorites containsObject:RMBusFavoriteID(route.routeID)]) {
                        [savedRoutes addObject:route];
                    }
                }
            }
            routes = savedRoutes;
            break;
        }
        case RMStatusBus:
            routes = RMBusRoutes();
            break;
    }
    self.subwayLines = lines;
    NSMutableArray *groups = [NSMutableArray array];
    NSMutableDictionary *groupsByColor = [NSMutableDictionary dictionary];
    for (RMTransitLine *line in lines) {
        NSNumber *color = @(line.colorIndex);
        NSMutableArray *group = [groupsByColor objectForKey:color];
        if (!group) {
            group = [NSMutableArray array];
            [groupsByColor setObject:group forKey:color];
            [groups addObject:group];
        }
        [group addObject:line];
    }
    self.subwayColorGroups = groups;
    self.busRoutes = routes;
    BOOL hasRoutes = lines.count || routes.count;
    [self setManualRefreshAction:@selector(refreshAlerts) enabled:hasRoutes];
    [self.tableView reloadData];
}

- (void)startRefreshing
{
    if (!self.subwayLines.count && !self.busRoutes.count) {
        return;
    }
    [self refreshAlerts];
    self.refreshTimer = [NSTimer scheduledTimerWithTimeInterval:60.0 target:self
        selector:@selector(refreshTimerDidFire:) userInfo:nil repeats:YES];
}

- (void)stopRefreshing
{
    [self.refreshTimer invalidate];
    self.refreshTimer = nil;
    [self endManualRefresh];
}

- (void)refreshAlerts
{
    BOOL fetchSubway = self.subwayLines.count && !self.subwayAlerts.loading;
    BOOL fetchBus = self.busRoutes.count && !self.busAlerts.loading;
    if (fetchSubway) {
        self.subwayAlerts.loading = YES;
    }
    if (fetchBus) {
        self.busAlerts.loading = YES;
    }
    if (fetchSubway) {
        [self refreshFeedForBuses:NO];
    }
    if (fetchBus) {
        [self refreshFeedForBuses:YES];
    }
}

- (void)refreshFeedForBuses:(BOOL)bus
{
    RMStatusAlertState *state = bus ? self.busAlerts : self.subwayAlerts;
    __weak RMStatusViewController *controller = self;
    void (^finish)(NSDictionary *) = ^(NSDictionary *alertsByRoute) {
        RMStatusViewController *current = controller;
        BOOL changed = !state.finishedLoading || (state.alertsByRoute != alertsByRoute &&
            ![state.alertsByRoute isEqualToDictionary:alertsByRoute]);
        state.loading = NO;
        state.finishedLoading = YES;
        state.alertsByRoute = alertsByRoute;
        if (changed && [current isViewLoaded] && (bus ? current.busRoutes.count : current.subwayLines.count)) {
            [current.tableView reloadData];
        }
        if ((!current.subwayLines.count || !current.subwayAlerts.loading) &&
            (!current.busRoutes.count || !current.busAlerts.loading)) {
            [current endManualRefresh];
        }
    };
    if (bus) {
        [RMSubwayAlerts loadBusByRouteWithCompletion:finish];
    } else {
        [RMSubwayAlerts loadByRouteWithCompletion:finish];
    }
}

- (void)refreshTimerDidFire:(NSTimer *)timer
{
    [self refreshAlerts];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return MAX(1, self.subwayColorGroups.count + (self.busRoutes.count > 0));
}

- (BOOL)isBusSection:(NSInteger)section
{
    return self.busRoutes.count && (NSUInteger)section == self.subwayColorGroups.count;
}

- (NSArray *)routesInSection:(NSInteger)section
{
    if ([self isBusSection:section]) {
        return self.busRoutes;
    }
    return (NSUInteger)section < self.subwayColorGroups.count ? [self.subwayColorGroups objectAtIndex:section] : nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    if (self.segments.selectedSegmentIndex != RMStatusFavorites || ![self routesInSection:section].count) {
        return nil;
    }
    return [self isBusSection:section] ? @"Bus" : section == 0 ? @"Subway" : nil;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return MAX(1, [self routesInSection:section].count);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    NSArray *routes = [self routesInSection:indexPath.section];
    if (!routes.count) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"StatusEmpty"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"StatusEmpty"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        BOOL favorites = self.segments.selectedSegmentIndex == RMStatusFavorites;
        cell.textLabel.text = favorites ? @"No favorite routes yet" : @"Routes unavailable";
        cell.detailTextLabel.text = favorites ? @"Open a route to add it to Favorites." : nil;
        return cell;
    }
    BOOL bus = [self isBusSection:indexPath.section];
    NSString *identifier = bus ? @"StatusBus" : @"StatusLine";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];
        cell.selectionStyle = UITableViewCellSelectionStyleGray;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.textLabel.font = [UIFont boldSystemFontOfSize:15.0];
        cell.textLabel.adjustsFontSizeToFitWidth = YES;
    }
    RMStatusAlertState *state = bus ? self.busAlerts : self.subwayAlerts;
    NSString *routeID;
    NSString *code;
    NSString *name;
    UIImage *image = nil;
    if (bus) {
        RMBusRoute *route = [routes objectAtIndex:indexPath.row];
        routeID = route.routeID;
        code = route.code;
        name = route.name;
        image = RMBusRouteBadgeImage(route);
    } else {
        RMTransitLine *line = [routes objectAtIndex:indexPath.row];
        routeID = line.routeID;
        code = line.bullet;
        name = line.name;
        image = RMRouteBulletImage(code);
    }
    NSUInteger count = [[state.alertsByRoute objectForKey:routeID] count];
    NSString *status = @"No current alerts";
    if (!state.alertsByRoute) {
        status = state.finishedLoading ? @"Alerts unavailable" : @"Checking alerts…";
    } else if (count > 0) {
        status = count == 1 ? @"1 service alert" : [NSString stringWithFormat:@"%lu service alerts", (unsigned long)count];
    }
    cell.imageView.image = image;
    cell.textLabel.text = name;
    cell.detailTextLabel.text = status;
    cell.accessibilityLabel = [NSString stringWithFormat:@"%@, %@, %@", code, name, status];
    return cell;
}

- (NSIndexPath *)tableView:(UITableView *)tableView willSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    return [self routesInSection:indexPath.section].count ? indexPath : nil;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSArray *routes = [self routesInSection:indexPath.section];
    if ((NSUInteger)indexPath.row >= routes.count || self.navigationController.topViewController != self) {
        return;
    }
    RMStatusRouteAlertViewController *details;
    if ([self isBusSection:indexPath.section]) {
        RMBusRoute *route = [routes objectAtIndex:indexPath.row];
        details = [[RMStatusRouteAlertViewController alloc] initWithBusRoute:route
            alerts:[self.busAlerts.alertsByRoute objectForKey:route.routeID]];
        details.favoriteID = RMBusFavoriteID(route.routeID);
    } else {
        RMTransitLine *line = [routes objectAtIndex:indexPath.row];
        details = [[RMStatusRouteAlertViewController alloc] initWithTransitLine:line
            alerts:[self.subwayAlerts.alertsByRoute objectForKey:line.routeID]];
        details.favoriteID = RMSubwayFavoriteID(line.routeID);
    }
    [self.navigationController pushViewController:details animated:YES];
}

@end
