#import "RMSubwayViewController.h"
#import "RMStationDetailsViewController.h"
#import "RMStationListCell.h"
#import "RMStationSearchViewController.h"
#import "RMSubwayLinesViewController.h"
#import "RMSubwayStation.h"
#import "RMTransitMap.h"
#import "RMTransitMapView.h"
#import "RMMapLocation.h"

#import "RMMapDrawer.h"
#import "RMRouteFavorites.h"
#import <QuartzCore/QuartzCore.h>

enum { RMNearbyStationLimit = 5 };

@interface RMFavoriteStationsController : RMTableViewController
@end

@implementation RMFavoriteStationsController {
    NSArray *_stations;
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    NSSet *favorites = RMFavoriteSubwayStations();
    NSMutableArray *stations = [NSMutableArray array];
    for (RMSubwayStation *station in RMSubwayStations()) {
        if ([favorites containsObject:station.complexID]) {
            [stations addObject:station];
        }
    }
    _stations = [stations copy];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return MAX(1, _stations.count);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path
{
    if (!_stations.count) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = @"No favorite stations yet";
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    RMStationListCell *cell = (RMStationListCell *)[tableView dequeueReusableCellWithIdentifier:@"FavoriteStation"];
    if (!cell) {
        cell = [[RMStationListCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"FavoriteStation"];
    }
    [cell displayStation:[_stations objectAtIndex:path.row] showBorough:YES];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path
{
    [tableView deselectRowAtIndexPath:path animated:YES];
    if (_stations.count) {
        RMStationDetailsViewController *details = [[RMStationDetailsViewController alloc] initWithStation:[_stations objectAtIndex:path.row]];
        [self.navigationController pushViewController:details animated:YES];
    }
}

@end

static const CGSize RMStationPopoverContentSize = {360.0, 460.0};

@interface RMStationPopoverNavigationController : UINavigationController
@end

@implementation RMStationPopoverNavigationController {
    BOOL _playedEntrance;
}

- (void)pushViewController:(UIViewController *)viewController animated:(BOOL)animated
{
    // iOS 6 can resize the popover to the incoming navigation page's preferred size.
    viewController.contentSizeForViewInPopover = RMStationPopoverContentSize;
    [super pushViewController:viewController animated:animated];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    if (_playedEntrance || !animated || ![UIView areAnimationsEnabled]) {
        return;
    }
    _playedEntrance = YES;
    // Animate only the content owned by this controller. UIKit positions the frame and arrow.
    CAKeyframeAnimation *bounce = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    bounce.values = @[@0.91, @1.025, @0.994, @1.0];
    bounce.keyTimes = @[@0.0, @0.60, @0.82, @1.0];
    bounce.duration = 0.24;
    [self.view.layer addAnimation:bounce forKey:@"StationPopoverEntrance"];
}

@end

@interface RMSubwayViewController () <RMTransitMapViewDelegate, UITableViewDataSource,
                                      UITableViewDelegate, UIGestureRecognizerDelegate,
                                      UIPopoverControllerDelegate>

@property (nonatomic, strong) RMTransitMapView *mapView;
@property (nonatomic, strong) UIView *panel;
@property (nonatomic, strong) UIPopoverController *stationPopover;
@property (nonatomic, strong) RMSubwayStation *popoverStation;
@property (nonatomic, strong) UITableView *stationTable;
@property (nonatomic, strong) UIToolbar *panelToolbar;
@property (nonatomic, strong) UIView *panelGrip;
@property (nonatomic, strong) UIBarButtonItem *panelButton;
@property (nonatomic, copy) NSArray *stations;
@property (nonatomic, copy) NSArray *focusedStations;
@property (nonatomic, strong) RMTransitLine *focusedLine;
@property (nonatomic) BOOL fitTransitOnAppear;
@property (nonatomic) BOOL fitInitialStations;
@property (nonatomic) BOOL animatingPanel;
@property (nonatomic) RMPanelPosition panelPosition;
@property (nonatomic) CGFloat dragStartHeight;
@property (nonatomic) CGSize layoutSize;
@property (nonatomic, strong) RMMapLocationRequest *locationRequest;
@property (nonatomic, strong) UIButton *locationButton;
@property (nonatomic, strong) CLLocation *pendingRecenter;
@property (nonatomic) BOOL recenterRequested;
@property (nonatomic) BOOL attemptedStartupLocation;
@property (nonatomic) BOOL interactedWithMap;

@end

@implementation RMSubwayViewController

- (instancetype)init
{
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        self.title = @"Subway";
        self.panelPosition = RMPanelPositionPartial;
        self.stations = @[];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor groupTableViewBackgroundColor];
    self.view.clipsToBounds = YES;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lines"
        style:UIBarButtonItemStyleBordered target:self action:@selector(showLines)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSearch
        target:self action:@selector(searchStations)];
    self.navigationItem.rightBarButtonItem.accessibilityLabel = @"Search subway stations";
    UIBarButtonItem *favorites = [[UIBarButtonItem alloc] initWithImage:RMFavoriteBarImage(YES) style:UIBarButtonItemStyleBordered
        target:self action:@selector(showFavoriteStations)];
    favorites.width = 24.0;
    self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Map"
        style:UIBarButtonItemStyleBordered target:nil action:NULL];
    favorites.accessibilityLabel = @"Favorite subway stations";
    self.navigationItem.rightBarButtonItems = @[self.navigationItem.rightBarButtonItem, favorites];
    self.mapView = [[RMTransitMapView alloc] initWithFrame:(CGRect){0}];
    self.mapView.delegate = self;
    self.mapView.line = self.focusedLine;
    self.mapView.stationCandidates = self.focusedStations ?: RMSubwayStations();
    [self.view addSubview:self.mapView];

    self.locationButton = RMMapLocationButton(self, @selector(recenterOnUser));
    [self.view addSubview:self.locationButton];

    self.panel = [[UIView alloc] initWithFrame:(CGRect){0}];
    self.panel.clipsToBounds = YES;
    [self.view addSubview:self.panel];

    self.stationTable = [[UITableView alloc] initWithFrame:(CGRect){0} style:UITableViewStylePlain];
    self.stationTable.rowHeight = RMMapDrawerRowHeight;
    self.stationTable.tableFooterView = [[UIView alloc] initWithFrame:(CGRect){0}];
    self.stationTable.delegate = self;
    self.stationTable.dataSource = self;
    [self.panel addSubview:self.stationTable];

    self.panelToolbar = [[UIToolbar alloc] initWithFrame:CGRectMake(0.0, 0.0, 0.0, RMPanelHeaderHeight)];
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0.0, 0.0, 132.0, RMPanelHeaderHeight)];
    title.text = @"Subway Stations";
    title.backgroundColor = [UIColor clearColor];
    title.font = [UIFont boldSystemFontOfSize:16.0];
    title.textColor = [UIColor whiteColor];
    title.shadowColor = [UIColor colorWithWhite:0.0 alpha:0.55];
    title.shadowOffset = CGSizeMake(0.0, -1.0);
    RMStyleMapDrawerBar(self.panelToolbar, title);
    UIBarButtonItem *heading = [[UIBarButtonItem alloc] initWithCustomView:title];
    UIBarButtonItem *space = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace
                                                                        target:nil action:NULL];
    self.panelButton = [[UIBarButtonItem alloc] initWithTitle:@"Expand"
        style:UIBarButtonItemStyleBordered target:self action:@selector(stepPanel)];
    self.panelButton.width = 76.0;
    self.panelToolbar.items = @[heading, space, self.panelButton];

    self.panelGrip = RMPanelGrabHandle();
    [self.panelToolbar addSubview:self.panelGrip];
    [self.panel addSubview:self.panelToolbar];
    [self updatePanelButton];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragPanel:)];
    pan.delegate = self;
    [self.panelToolbar addGestureRecognizer:pan];
}

- (void)dealloc
{
    [_locationRequest cancel];
    _mapView.delegate = nil;
    _stationTable.delegate = nil;
    _stationTable.dataSource = nil;
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    CGSize size = self.view.bounds.size;
    if (CGSizeEqualToSize(self.layoutSize, size)) {
        return;
    }
    self.layoutSize = size;
    CGFloat panelHeight = RMPanelHeight(self.panelPosition, size.height);
    CGFloat collapsedHeight = RMPanelHeight(RMPanelPositionCollapsed, size.height);
    CGRect mapFrame = CGRectMake(0.0, 0.0, size.width, size.height - collapsedHeight);
    BOOL tablet = UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad;
    if (tablet) {
        [self.mapView layoutForTabletWithFrame:mapFrame exposedHeight:size.height - panelHeight];
    } else {
        self.mapView.frame = mapFrame;
        self.mapView.exposedHeight = size.height - panelHeight;
    }
    self.panel.frame = CGRectMake(0.0, size.height - panelHeight, size.width, size.height);
    [self positionLocationButtonAbovePanelHeight:panelHeight];
    self.panelToolbar.frame = CGRectMake(0.0, 0.0, size.width, RMPanelHeaderHeight);
    self.panelGrip.center = CGPointMake(size.width / 2.0, RMPanelHeaderHeight / 2.0);
    self.stationTable.frame = CGRectMake(0.0, RMPanelHeaderHeight, size.width,
                                         MAX(0.0, size.height - RMPanelHeaderHeight));
    [self updateTableViewportForPanelHeight:panelHeight];
    if (!self.fitInitialStations && self.mapView.bounds.size.width > 0.0 &&
        self.mapView.bounds.size.height > 0.0) {
        self.fitInitialStations = YES;
        MKMapPoint northwest = MKMapPointForCoordinate(CLLocationCoordinate2DMake(40.7687, -73.9987));
        MKMapPoint southeast = MKMapPointForCoordinate(CLLocationCoordinate2DMake(40.7407, -73.9727));
        MKMapRect midtown = MKMapRectMake(northwest.x, northwest.y, southeast.x - northwest.x,
                                          southeast.y - northwest.y);
        [self.mapView fitMapRect:midtown edgePadding:UIEdgeInsetsZero];
        [self fitStationsOnMap];
    } else if (tablet) {
        [self updateStationsForMap];
    }
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    [self updateStationsForMap];
    [self startLocatingAtLaunch];
    if (self.fitTransitOnAppear) {
        self.fitTransitOnAppear = NO;
        if (self.panelPosition != RMPanelPositionCollapsed) {
            [self snapPanelToPosition:RMPanelPositionCollapsed completion:^{
                [self fitTransitMap];
            }];
        } else {
            [self fitTransitMap];
        }
    }
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    [self dismissStationPopoverAnimated:NO];
    self.pendingRecenter = nil;
    [self stopLocating];
}

- (void)willRotateToInterfaceOrientation:(UIInterfaceOrientation)orientation duration:(NSTimeInterval)duration
{
    [super willRotateToInterfaceOrientation:orientation duration:duration];
    // The pin can move behind the drawer as the map changes shape.
    [self dismissStationPopoverAnimated:NO];
}

- (void)viewDidUnload
{
    [super viewDidUnload];
    // iOS 5 can unload an off-screen tab. Release its GL view and rebuild the layout on return.
    self.mapView.delegate = nil;
    self.stationTable.dataSource = nil;
    self.stationTable.delegate = nil;
    self.mapView = nil;
    self.stationTable = nil;
    self.panel = nil;
    self.panelToolbar = nil;
    self.panelGrip = nil;
    self.panelButton = nil;
    self.locationButton = nil;
    self.layoutSize = CGSizeZero;
    self.fitInitialStations = NO;
}

- (void)didReceiveMemoryWarning
{
    [super didReceiveMemoryWarning];
    if ([self isViewLoaded]) {
        [self.mapView discardCachedMapDetails];
    }
}

- (void)startLocatingAtLaunch
{
    if (!self.attemptedStartupLocation && [CLLocationManager locationServicesEnabled] &&
        [CLLocationManager authorizationStatus] == kCLAuthorizationStatusAuthorized) {
        self.attemptedStartupLocation = YES;
        [self requestLocationForRecenter:NO];
    }
}

- (void)recenterOnUser
{
    self.interactedWithMap = YES;
    [self requestLocationForRecenter:YES];
}

- (void)requestLocationForRecenter:(BOOL)recenter
{
    if (recenter) {
        self.recenterRequested = YES;
        self.locationButton.enabled = NO;
        self.locationButton.accessibilityValue = @"Locating";
    }
    if (!self.locationRequest) {
        self.locationRequest = [[RMMapLocationRequest alloc] init];
    }
    __weak RMSubwayViewController *weakSelf = self;
    [self.locationRequest startUsingCachedLocation:YES completion:^(CLLocation *fix, NSString *message) {
        RMSubwayViewController *controller = weakSelf;
        BOOL requested = controller.recenterRequested;
        controller.recenterRequested = NO;
        controller.locationButton.enabled = YES;
        controller.locationButton.accessibilityValue = nil;
        if (fix) {
            [controller useLocation:fix recenter:requested];
        } else if (requested) {
            RMShowMapLocationMessage(message);
        }
    }];
}

- (void)stopLocating
{
    [self.locationRequest cancel];
    self.recenterRequested = NO;
    self.locationButton.enabled = YES;
    self.locationButton.accessibilityValue = nil;
}

- (void)useLocation:(CLLocation *)fix recenter:(BOOL)recenter
{
    MKMapPoint point = MKMapPointForCoordinate(fix.coordinate);
    MKMapRect network = RMTransitMapBounds(nil);
    if (!MKMapRectContainsPoint(MKMapRectInset(network, -0.15 * network.size.width,
                                              -0.15 * network.size.height), point)) {
        if (recenter) {
            RMShowMapLocationMessage(@"You are outside the New York subway map area.");
        }
        return;
    }
    [self.mapView showUserLocation:fix.coordinate];
    if (recenter) {
        [self revealLocation:fix];
    } else if (!self.interactedWithMap && !self.focusedLine && self.mapView.exposedHeight >= 80.0) {
        [self centerMapOnLocation:fix];
    }
}

- (void)revealLocation:(CLLocation *)fix
{
    if (self.animatingPanel) {
        self.pendingRecenter = fix;
    } else if (self.mapView.exposedHeight < 80.0) {
        [self snapPanelToPosition:RMPanelPositionPartial completion:^{
            if (self.view.window && self.navigationController.topViewController == self) {
                [self centerMapOnLocation:fix];
            }
        }];
    } else {
        [self centerMapOnLocation:fix];
    }
}

- (void)centerMapOnLocation:(CLLocation *)fix
{
    MKMapPoint point = MKMapPointForCoordinate(fix.coordinate);
    double radius = MAX(650.0, fix.horizontalAccuracy) * MKMapPointsPerMeterAtLatitude(fix.coordinate.latitude);
    MKMapRect area = MKMapRectMake(point.x - radius, point.y - radius, 2.0 * radius, 2.0 * radius);
    CGFloat covered = MAX(0.0, self.mapView.bounds.size.height - self.mapView.exposedHeight);
    [self.mapView fitMapRect:area edgePadding:UIEdgeInsetsMake(16.0, 16.0, covered + 16.0, 16.0)];
}

- (void)transitMapViewWillInteract:(RMTransitMapView *)mapView
{
    self.interactedWithMap = YES;
}

- (void)positionLocationButtonAbovePanelHeight:(CGFloat)panelHeight
{
    CGFloat inset = 8.0;
    CGFloat exposed = self.layoutSize.height - panelHeight;
    self.locationButton.frame = CGRectMake(inset, MAX(inset, exposed - RMLocationButtonSize - inset),
                                          RMLocationButtonSize, RMLocationButtonSize);
    self.locationButton.hidden = exposed < RMLocationButtonSize + 2.0 * inset;
}

- (void)movePanelToHeight:(CGFloat)height
{
    // Keep the station content and map viewport at a fixed size while the panel moves.
    self.panel.center = CGPointMake(self.layoutSize.width / 2.0, self.layoutSize.height * 1.5 - height);
    [self positionLocationButtonAbovePanelHeight:height];
}

- (void)updateTableViewportForPanelHeight:(CGFloat)height
{
    CGFloat visibleRowsHeight = MAX(0.0, height - RMPanelHeaderHeight);
    CGFloat coveredHeight = MAX(0.0, self.stationTable.bounds.size.height - visibleRowsHeight);
    UIEdgeInsets insets = UIEdgeInsetsMake(0.0, 0.0, coveredHeight, 0.0);
    CGPoint offset = self.stationTable.contentOffset;
    CGFloat maximumOffset = MAX(0.0, self.stationTable.contentSize.height - visibleRowsHeight);
    self.stationTable.contentInset = insets;
    self.stationTable.scrollIndicatorInsets = insets;
    [self.stationTable setContentOffset:CGPointMake(0.0, MIN(maximumOffset, MAX(0.0, offset.y))) animated:NO];
}

- (void)updatePanelButton
{
    BOOL full = self.panelPosition == RMPanelPositionFull;
    self.panelButton.title = RMPanelButtonTitle(self.panelPosition);
    self.panelButton.accessibilityLabel = full ? @"Collapse station panel" : @"Expand station panel";
    self.panelButton.accessibilityValue = [@[@"Collapsed", @"Partially expanded", @"Expanded",
                                            @"Full station list"] objectAtIndex:self.panelPosition];
}

- (void)snapPanelToPosition:(RMPanelPosition)position completion:(void (^)(void))completion
{
    CGFloat height = RMPanelHeight(position, self.layoutSize.height);
    self.animatingPanel = YES;
    self.panelPosition = position;
    [self updatePanelButton];
    [UIView animateWithDuration:0.18 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        [self movePanelToHeight:height];
    } completion:^(BOOL finished) {
        CGFloat finalHeight = RMPanelHeight(self.panelPosition, self.layoutSize.height);
        if (!finished) {
            [self movePanelToHeight:finalHeight];
        }
        [self updateTableViewportForPanelHeight:finalHeight];
        self.mapView.exposedHeight = self.layoutSize.height - finalHeight;
        self.animatingPanel = NO;
        if (completion) {
            completion();
        }
        CLLocation *recenter = self.pendingRecenter;
        self.pendingRecenter = nil;
        if (recenter) {
            [self revealLocation:recenter];
        }
    }];
}

- (void)stepPanel
{
    if (!self.animatingPanel) {
        RMPanelPosition next = self.panelPosition == RMPanelPositionFull
            ? RMPanelPositionCollapsed : self.panelPosition + 1;
        [self snapPanelToPosition:next completion:nil];
    }
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gesture
{
    CGPoint velocity = [(UIPanGestureRecognizer *)gesture velocityInView:self.view];
    return !self.animatingPanel && fabs(velocity.y) > fabs(velocity.x);
}

- (void)dragPanel:(UIPanGestureRecognizer *)pan
{
    CGFloat available = self.layoutSize.height;
    switch (pan.state) {
        case UIGestureRecognizerStateBegan:
            self.dragStartHeight = available - self.panel.frame.origin.y;
            [pan setTranslation:CGPointMake(0.0, 0.0) inView:self.view];
            break;
        case UIGestureRecognizerStateChanged: {
            CGFloat height = RMDraggedPanelHeight(self.dragStartHeight, [pan translationInView:self.view].y, available);
            [self movePanelToHeight:height];
            break;
        }
        case UIGestureRecognizerStateEnded: {
            CGFloat velocity = [pan velocityInView:self.view].y;
            CGFloat height = RMDraggedPanelHeight(self.dragStartHeight, [pan translationInView:self.view].y, available);
            [self movePanelToHeight:height];
            RMPanelPosition closest = RMClosestPanelPosition(height, velocity, available, self.panelPosition);
            [self snapPanelToPosition:closest completion:nil];
            break;
        }
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed:
            [self snapPanelToPosition:self.panelPosition completion:nil];
            break;
        default:
            break;
    }
}

- (void)fitStationsOnMap
{
    if (!self.stations.count) {
        return;
    }
    MKMapRect area = MKMapRectNull;
    for (NSUInteger index = 0; index < MIN(3, self.stations.count); index++) {
        RMSubwayStation *station = [self.stations objectAtIndex:index];
        MKMapPoint point = MKMapPointForCoordinate(station.coordinate);
        area = MKMapRectUnion(area, MKMapRectMake(point.x, point.y, 1.0, 1.0));
    }
    CGFloat visibleMapHeight = self.layoutSize.height - RMPanelHeight(self.panelPosition, self.layoutSize.height);
    CGFloat coveredMapHeight = MAX(0.0, self.mapView.bounds.size.height - visibleMapHeight);
    [self.mapView fitMapRect:area
               edgePadding:UIEdgeInsetsMake(40.0, 28.0, 24.0 + coveredMapHeight, 28.0)];
}

- (void)showFavoriteStations
{
    self.interactedWithMap = YES;
    RMFavoriteStationsController *favorites = [[RMFavoriteStationsController alloc] initWithStyle:UITableViewStylePlain];
    favorites.title = @"Favorite Stations";
    [self.navigationController pushViewController:favorites animated:YES];
}

- (void)searchStations
{
    self.interactedWithMap = YES;
    if (self.navigationController.topViewController == self) {
        RMStationSearchViewController *search = [[RMStationSearchViewController alloc] init];
        [self.navigationController pushViewController:search animated:YES];
    }
}

- (void)showLines
{
    self.interactedWithMap = YES;
    if (self.navigationController.topViewController != self) {
        return;
    }
    __weak RMSubwayViewController *weakController = self;
    RMSubwayLinesViewController *lines = [[RMSubwayLinesViewController alloc] initWithSelection:^(RMTransitLine *line) {
        RMSubwayViewController *controller = weakController;
        [controller showTransitLine:line];
        controller.fitTransitOnAppear = YES;
        [controller.navigationController popToViewController:controller animated:YES];
    }];
    [self.navigationController pushViewController:lines animated:YES];
}

- (void)showTransitLine:(RMTransitLine *)line
{
    self.focusedLine = line;
    self.mapView.line = line;
    self.navigationItem.title = line ? [NSString stringWithFormat:@"%@ Line", line.bullet] : self.title;
    self.focusedStations = nil;
    if (line) {
        NSMutableArray *stations = [NSMutableArray array];
        for (RMSubwayStation *station in RMSubwayStations()) {
            if ([line.stationIDs containsObject:station.complexID]) {
                [stations addObject:station];
            }
        }
        self.focusedStations = stations;
    }
    self.mapView.stationCandidates = self.focusedStations ?: RMSubwayStations();
    [self updateStationsForMap];
}

- (void)fitTransitMap
{
    [self.mapView fitMapRect:RMTransitMapBounds(self.focusedLine)
               edgePadding:UIEdgeInsetsMake(28.0, 20.0, 22.0, 20.0)];
}

static double RMStationDistanceSquared(RMSubwayStation *station, CLLocationCoordinate2D center)
{
    double dy = station.coordinate.latitude - center.latitude;
    double dx = (station.coordinate.longitude - center.longitude) * 0.76;
    return dx * dx + dy * dy;
}

- (void)updateStationsForMap
{
    CGFloat mapHeight = self.mapView.bounds.size.height;
    if (!self.fitInitialStations || mapHeight <= 0.0) {
        return;
    }
    CGFloat exposed = self.mapView.exposedHeight;
    if (exposed <= 0.0) {
        exposed = self.layoutSize.height - RMPanelHeight(RMPanelPositionPartial, self.layoutSize.height);
    }
    CGPoint focusPoint = CGPointMake(self.mapView.bounds.size.width / 2.0, MIN(mapHeight, exposed) / 2.0);
    CLLocationCoordinate2D focus = [self.mapView coordinateAtPoint:focusPoint];
    NSArray *candidates = self.focusedStations ?: RMSubwayStations();
    NSUInteger indices[RMNearbyStationLimit];
    double distances[RMNearbyStationLimit];
    NSUInteger count = 0;
    const double maximumDistanceSquared = 0.012 * 0.012; // About 1.3 km at NYC latitude.
    NSSet *favorites = RMFavoriteSubwayStations();
    // Keep a small sorted list in one pass when the camera settles.
    for (NSUInteger index = 0; index < candidates.count; index++) {
        RMSubwayStation *station = [candidates objectAtIndex:index];
        double distance = RMStationDistanceSquared(station, focus);
        if (distance > maximumDistanceSquared) {
            continue;
        }
        if ([favorites containsObject:station.complexID]) {
            distance -= maximumDistanceSquared + 1.0;
        }
        if (count == RMNearbyStationLimit && distance >= distances[count - 1]) {
            continue;
        }
        NSUInteger insertion = MIN(count, RMNearbyStationLimit - 1);
        while (insertion > 0 && distance < distances[insertion - 1]) {
            indices[insertion] = indices[insertion - 1];
            distances[insertion] = distances[insertion - 1];
            insertion--;
        }
        indices[insertion] = index;
        distances[insertion] = distance;
        count = MIN(count + 1, RMNearbyStationLimit);
    }
    NSMutableArray *ordered = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger index = 0; index < count; index++) {
        [ordered addObject:[candidates objectAtIndex:indices[index]]];
    }
    if (![self.stations isEqualToArray:ordered]) {
        self.stations = ordered;
        [self.stationTable reloadData];
        [self.stationTable setContentOffset:CGPointMake(0.0, 0.0) animated:NO];
    }

}

- (void)transitMapViewDidMove:(RMTransitMapView *)mapView
{
    [self updateStationsForMap];
}

- (void)transitMapView:(RMTransitMapView *)mapView didSelectStation:(MKPointAnnotation *)station
{
    NSUInteger row = station ? [self.stations indexOfObjectIdenticalTo:station] : NSNotFound;
    if (row != NSNotFound) {
        NSIndexPath *path = [NSIndexPath indexPathForRow:row inSection:0];
        [self.stationTable selectRowAtIndexPath:path animated:NO scrollPosition:UITableViewScrollPositionNone];
    } else if (self.stationTable.indexPathForSelectedRow) {
        [self.stationTable deselectRowAtIndexPath:self.stationTable.indexPathForSelectedRow animated:NO];
    }
}

- (void)transitMapView:(RMTransitMapView *)mapView openStation:(MKPointAnnotation *)station
{
    [self showStationDetails:(RMSubwayStation *)station];
}

- (BOOL)transitMapView:(RMTransitMapView *)mapView presentStation:(MKPointAnnotation *)annotation
           fromPinRect:(CGRect)pinRect
{
    if (UI_USER_INTERFACE_IDIOM() != UIUserInterfaceIdiomPad ||
        self.navigationController.topViewController != self || !mapView.window ||
        ![annotation isKindOfClass:[RMSubwayStation class]]) {
        return NO;
    }
    [self dismissStationPopoverAnimated:NO];
    RMSubwayStation *station = (RMSubwayStation *)annotation;
    RMStationDetailsViewController *details = [[RMStationDetailsViewController alloc] initWithStation:station];
    details.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Full Screen"
        style:UIBarButtonItemStyleBordered target:self action:@selector(openStationFullScreen)];
    details.contentSizeForViewInPopover = RMStationPopoverContentSize;
    UINavigationController *navigation = [[RMStationPopoverNavigationController alloc]
        initWithRootViewController:details];
    navigation.contentSizeForViewInPopover = RMStationPopoverContentSize;
    self.stationPopover = [[UIPopoverController alloc] initWithContentViewController:navigation];
    self.stationPopover.delegate = self;
    self.stationPopover.popoverContentSize = RMStationPopoverContentSize;
    self.popoverStation = station;
    CGRect anchor = [mapView convertRect:pinRect toView:self.view];
    CGFloat roomOnLeft = CGRectGetMinX(anchor) - CGRectGetMinX(self.view.bounds);
    // An arrow on the right edge places the popover to the left of the pin.
    UIPopoverArrowDirection directions = roomOnLeft >= RMStationPopoverContentSize.width + 40.0
        ? UIPopoverArrowDirectionRight : UIPopoverArrowDirectionAny;
    [self.stationPopover presentPopoverFromRect:pinRect inView:mapView
                       permittedArrowDirections:directions animated:YES];
    return YES;
}

- (void)openStationFullScreen
{
    RMSubwayStation *station = self.popoverStation;
    [self dismissStationPopoverAnimated:NO];
    if (station) {
        [self showStationDetails:station];
    }
}

- (void)dismissStationPopoverAnimated:(BOOL)animated
{
    self.stationPopover.delegate = nil;
    [self.stationPopover dismissPopoverAnimated:animated];
    self.stationPopover = nil;
    self.popoverStation = nil;
}

- (void)popoverControllerDidDismissPopover:(UIPopoverController *)popoverController
{
    if (popoverController == self.stationPopover) {
        self.stationPopover = nil;
        self.popoverStation = nil;
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return MAX(1, self.stations.count);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (!self.stations.count) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"NoNearbyStations"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"NoNearbyStations"];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            cell.textLabel.font = [UIFont systemFontOfSize:14.0];
            cell.textLabel.textColor = [UIColor darkGrayColor];
            cell.textLabel.text = @"No subway stations nearby";
        }
        return cell;
    }
    static NSString *const identifier = @"Station";
    RMStationListCell *cell = (RMStationListCell *)[tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[RMStationListCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
    }
    RMSubwayStation *station = [self.stations objectAtIndex:indexPath.row];
    [cell displayStation:station showBorough:NO];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ((NSUInteger)indexPath.row < self.stations.count) {
        [self showStationDetails:[self.stations objectAtIndex:indexPath.row]];
    }
}

- (void)showStationDetails:(RMSubwayStation *)station
{
    if (self.navigationController.topViewController == self) {
        RMStationDetailsViewController *details = [[RMStationDetailsViewController alloc] initWithStation:station];
        [self.navigationController pushViewController:details animated:YES];
    }
}

@end
