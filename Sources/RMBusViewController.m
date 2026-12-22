#import "RMPlatformUI.h"
#import "RMSearchKeyboard.h"
#import "RMBusViewController.h"
#import "RMBusNearbyPanel.h"
#import "RMBusRoutes.h"
#import "RMBusTime.h"
#import "RMRouteFavorites.h"
#import "RMTransitMapView.h"
#import "RMMapLocation.h"
#import "RMMapDrawer.h"

static BOOL RMBusRouteIsFavorite(RMBusRoute *route)
{
    return [RMFavoriteRoutes() containsObject:RMBusFavoriteID(route.routeID)];
}

static NSString *RMBusDirectionLabel(NSString *terminal)
{
    return terminal.length ? [NSString stringWithFormat:@"Toward %@", terminal] : @"Direction unavailable";
}

@interface RMBusFavoriteButton : UIButton
@property (nonatomic, strong) RMBusRoute *route;
+ (void)showForRoute:(RMBusRoute *)route inCell:(UITableViewCell *)cell labeled:(BOOL)labeled;
@end

@implementation RMBusFavoriteButton

+ (void)showForRoute:(RMBusRoute *)route inCell:(UITableViewCell *)cell labeled:(BOOL)labeled
{
    if (!route) {
        cell.accessoryView = nil;
        return;
    }
    RMBusFavoriteButton *button = (RMBusFavoriteButton *)cell.accessoryView;
    if (!button) {
        button = [[RMBusFavoriteButton alloc] initWithFrame:CGRectMake(0.0, 0.0, labeled ? 62.0 : 42.0, 44.0)];
        button.titleLabel.font = [UIFont systemFontOfSize:labeled ? 13.0 : 24.0];
        [button setTitle:(labeled ? @"☆ Route" : @"☆") forState:UIControlStateNormal];
        [button setTitle:(labeled ? @"★ Route" : @"★") forState:UIControlStateSelected];
        [button setTitleColor:[UIColor colorWithWhite:0.38 alpha:1.0] forState:UIControlStateNormal];
        [button setTitleColor:[UIColor colorWithRed:0.63 green:0.38 blue:0.03 alpha:1.0] forState:UIControlStateSelected];
        [button addTarget:button action:@selector(toggleFavorite) forControlEvents:UIControlEventTouchUpInside];
        cell.accessoryView = button;
    }
    button.route = route;
    [button updateFavoriteState];
}

- (void)updateFavoriteState
{
    self.selected = RMBusRouteIsFavorite(self.route);
    NSString *format = self.selected ? @"Remove %@ from Favorites" : @"Add %@ to Favorites";
    self.accessibilityLabel = [NSString stringWithFormat:format, self.route.code];
}

- (void)toggleFavorite
{
    RMToggleFavoriteRoute(RMBusFavoriteID(self.route.routeID));
    [self updateFavoriteState];
    // A stop may list the same route in both directions.
    UIView *view = self.superview;
    while (view && ![view isKindOfClass:[UITableView class]]) {
        view = view.superview;
    }
    for (UITableViewCell *cell in [(UITableView *)view visibleCells]) {
        RMBusFavoriteButton *button = (RMBusFavoriteButton *)cell.accessoryView;
        if ([button isKindOfClass:[RMBusFavoriteButton class]] && button.route == self.route && button != self) {
            [button updateFavoriteState];
        }
    }
}

@end

@interface RMBusViewController () <RMTransitMapViewDelegate, UIActionSheetDelegate>
- (void)showRoute:(RMBusRoute *)route directionIndex:(NSUInteger)directionIndex;
@end

static NSString * const RMBusFavoriteStopsKey = @"RMBusFavoriteStops";

NSArray *RMBusFavoriteStops(void)
{
    return [[NSUserDefaults standardUserDefaults] arrayForKey:RMBusFavoriteStopsKey] ?: @[];
}

NSUInteger RMBusFavoriteStopIndex(NSArray *favorites, NSString *routeID, NSString *stopID, NSString *direction)
{
    return [favorites indexOfObjectPassingTest:^BOOL(NSDictionary *entry, __unused NSUInteger index, __unused BOOL *stop) {
        return [[entry objectForKey:@"route"] isEqualToString:routeID] && [[entry objectForKey:@"stop"] isEqualToString:stopID] &&
            [[entry objectForKey:@"direction"] isEqualToString:direction ?: @""];
    }];
}

@interface RMBusStopViewController : RMTableViewController <UIAlertViewDelegate>
@property (nonatomic, strong) RMBusRoute *route;
@property (nonatomic, copy) NSString *stopID;
@property (nonatomic, copy) NSString *stopName;
@property (nonatomic, copy) NSString *direction;
@property (nonatomic, copy) NSString *terminal;
@property (nonatomic, copy) NSString *travelDirection;
@property (nonatomic, copy) NSArray *arrivals;
@property (nonatomic, copy) NSString *status;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic) NSTimeInterval receivedAt;
@property (nonatomic) NSUInteger requestGeneration;
@property (nonatomic) BOOL loading;
@property (nonatomic) BOOL canRefresh;
- (instancetype)initWithRoute:(RMBusRoute *)route stop:(NSArray *)stop group:(NSDictionary *)group;
@end

@implementation RMBusStopViewController

- (instancetype)initWithRoute:(RMBusRoute *)route stop:(NSArray *)stop group:(NSDictionary *)group
{
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        self.title = @"Arrivals";
        self.route = route;
        self.stopID = [stop objectAtIndex:0];
        self.stopName = [stop objectAtIndex:1];
        self.direction = [group objectForKey:@"direction"];
        self.terminal = [group objectForKey:@"terminal"];
        self.travelDirection = RMBusTravelDirection(route, group, self.stopID);
        self.status = @"Checking live arrivals…";
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.tableView.rowHeight = 64.0;
    if (!RMBusTimeUsesSharedService()) {
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"API Key"
            style:UIBarButtonItemStyleBordered target:self action:@selector(editKey)];
    }
    [self setManualRefreshAction:@selector(refreshArrivals) enabled:YES];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self refreshArrivals];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:30.0 target:self
        selector:@selector(refreshTimerDidFire:) userInfo:nil repeats:YES];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    [self.timer invalidate];
    self.timer = nil;
    self.requestGeneration++;
    self.loading = NO;
    [self endManualRefresh];
}

- (void)refreshTimerDidFire:(NSTimer *)timer
{
    if (self.canRefresh) {
        [self refreshArrivals];
    }
}

- (void)refreshArrivals
{
    if (self.loading) {
        return;
    }
    self.loading = YES;
    NSUInteger generation = ++self.requestGeneration;
    __weak RMBusStopViewController *controller = self;
    RMLoadBusArrivals(self.stopID, self.route.routeID, self.direction, ^(RMBusTimeResult result, NSArray *arrivals) {
        RMBusStopViewController *current = controller;
        if (!current || current.requestGeneration != generation) {
            return;
        }
        current.loading = NO;
        current.canRefresh = result == RMBusTimeAvailable || result == RMBusTimeUnavailable;
        current.arrivals = arrivals;
        current.receivedAt = [[NSProcessInfo processInfo] systemUptime];
        switch (result) {
            case RMBusTimeAvailable:
                current.status = @"No live predictions at this stop.";
                break;
            case RMBusTimeNeedsKey:
                current.status = @"Tap API Key to enable Bus Time arrivals.";
                break;
            case RMBusTimeKeyRejected:
                current.status = @"Bus Time rejected the API key.";
                break;
            case RMBusTimeUnavailable:
                current.status = @"Live arrivals unavailable. Pull to retry.";
                break;
        }
        [current.tableView reloadData];
        [current endManualRefresh];
    });
}

- (void)editKey
{
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:@"MTA Bus Time"
        message:@"Enter your developer API key. Save an empty field to clear the key."
        delegate:self cancelButtonTitle:@"Cancel" otherButtonTitles:@"Get Key", @"Save", nil];
    alert.alertViewStyle = UIAlertViewStyleSecureTextInput;
    UITextField *input = [alert textFieldAtIndex:0];
    input.autocorrectionType = UITextAutocorrectionTypeNo;
    input.autocapitalizationType = UITextAutocapitalizationTypeNone;
    [alert show];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex
{
    if (buttonIndex == 1) {
        [[UIApplication sharedApplication] openURL:[NSURL URLWithString:@"https://register.developer.obanyc.com/"]];
    } else if (buttonIndex == 2) {
        if (!RMSaveBusTimeKey([alertView textFieldAtIndex:0].text)) {
            [[[UIAlertView alloc] initWithTitle:@"Bus Time" message:@"Could not save the API key."
                delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
            return;
        }
        self.requestGeneration++;
        self.loading = NO;
        self.arrivals = nil;
        self.status = @"Checking live arrivals…";
        [self.tableView reloadData];
        [self refreshArrivals];
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    return section == 0 ? self.stopName : @"Live Arrivals";
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return section == 0 ? 3 : MAX(1, self.arrivals.count);
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath
{
    return indexPath.section == 0 && indexPath.row > 0 ? 44.0 : tableView.rowHeight;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.section == 0 && indexPath.row > 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        BOOL isStop = indexPath.row == 1;
        BOOL saved = isStop ?
            RMBusFavoriteStopIndex(RMBusFavoriteStops(), self.route.routeID, self.stopID, self.direction) != NSNotFound :
            RMBusRouteIsFavorite(self.route);
        cell.textLabel.text = isStop ? (saved ? @"Remove Favorite Stop" : @"Favorite Stop") :
            (saved ? @"Remove Favorite Bus Route" : @"Favorite Bus Route");
        cell.textLabel.font = [UIFont systemFontOfSize:14.0];
        cell.accessoryType = saved ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        return cell;
    }
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"BusArrival"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"BusArrival"];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.font = [UIFont boldSystemFontOfSize:15.0];
        cell.textLabel.numberOfLines = 2;
    }
    if (indexPath.section == 0) {
        cell.textLabel.text = RMBusDirectionLabel(self.terminal);
        cell.detailTextLabel.text = self.travelDirection.length ?
            [NSString stringWithFormat:@"%@ · %@", self.route.code, self.travelDirection] : self.route.code;
        return cell;
    }
    if (!self.arrivals.count) {
        cell.textLabel.text = self.status;
        cell.detailTextLabel.text = nil;
        return cell;
    }
    RMBusArrival *arrival = [self.arrivals objectAtIndex:indexPath.row];
    NSTimeInterval elapsed = [[NSProcessInfo processInfo] systemUptime] - self.receivedAt;
    cell.textLabel.text = arrival.destination.length ? [NSString stringWithFormat:@"To %@", arrival.destination] :
        @"Destination unconfirmed";
    cell.detailTextLabel.text = RMBusArrivalTimeText(arrival, elapsed);
    return cell;
}

- (NSIndexPath *)tableView:(UITableView *)tableView willSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    return indexPath.section == 0 && indexPath.row > 0 ? indexPath : nil;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row == 2) {
        RMToggleFavoriteRoute(RMBusFavoriteID(self.route.routeID));
        [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
        return;
    }
    NSMutableArray *favorites = [RMBusFavoriteStops() mutableCopy];
    NSUInteger index = RMBusFavoriteStopIndex(favorites, self.route.routeID, self.stopID, self.direction);
    if (index == NSNotFound) {
        [favorites addObject:@{@"route": self.route.routeID, @"stop": self.stopID, @"name": self.stopName,
            @"direction": self.direction ?: @"", @"terminal": self.terminal ?: @"",
            @"travel": self.travelDirection ?: @""}];
    } else {
        [favorites removeObjectAtIndex:index];
    }
    [[NSUserDefaults standardUserDefaults] setObject:favorites forKey:RMBusFavoriteStopsKey];
    [tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
}

@end

@interface RMBusFavoriteStopsController : RMTableViewController
@end

@implementation RMBusFavoriteStopsController {
    NSArray *_favorites;
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    _favorites = RMBusFavoriteStops();
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return MAX(1, _favorites.count);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"FavoriteStop"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"FavoriteStop"];
    }
    NSDictionary *entry = _favorites.count ? [_favorites objectAtIndex:indexPath.row] : nil;
    NSString *code = [[entry objectForKey:@"route"] componentsSeparatedByString:@"_"].lastObject;
    NSString *travel = [entry objectForKey:@"travel"];
    cell.textLabel.text = entry ? [entry objectForKey:@"name"] : @"No favorite stops yet";
    cell.detailTextLabel.text = entry ? [NSString stringWithFormat:@"%@%@%@ · %@", code,
        travel.length ? @" · " : @"", travel ?: @"", RMBusDirectionLabel([entry objectForKey:@"terminal"])]
        : @"Save a stop from its Arrivals screen.";
    cell.accessoryType = entry ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    cell.selectionStyle = entry ? UITableViewCellSelectionStyleBlue : UITableViewCellSelectionStyleNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (!_favorites.count) {
        return;
    }
    NSDictionary *entry = [_favorites objectAtIndex:indexPath.row];
    for (RMBusRoute *route in RMBusRoutes()) {
        if ([route.routeID isEqualToString:[entry objectForKey:@"route"]]) {
            NSDictionary *group = @{@"direction": [entry objectForKey:@"direction"], @"terminal": [entry objectForKey:@"terminal"]};
            RMBusStopViewController *arrivals = [[RMBusStopViewController alloc] initWithRoute:route
                stop:@[[entry objectForKey:@"stop"], [entry objectForKey:@"name"]] group:group];
            arrivals.travelDirection = [entry objectForKey:@"travel"];
            [self.navigationController pushViewController:arrivals animated:YES];
            return;
        }
    }
}

@end

@interface RMBusSearchTable : RMTableViewController <UISearchBarDelegate>
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, copy) NSString *unloadedSearchText;
- (void)addSearchBarWithPlaceholder:(NSString *)placeholder;
@end

@implementation RMBusSearchTable

- (void)addSearchBarWithPlaceholder:(NSString *)placeholder
{
    self.searchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0.0, 0.0, self.view.bounds.size.width, 44.0)];
    self.searchBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.searchBar.placeholder = placeholder;
    self.searchBar.text = self.unloadedSearchText;
    self.unloadedSearchText = nil;
    self.searchBar.autocorrectionType = UITextAutocorrectionTypeNo;
    self.searchBar.delegate = self;
    self.tableView.tableHeaderView = self.searchBar;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:)
        name:UIKeyboardWillChangeFrameNotification object:nil];
}

- (void)dealloc
{
    _searchBar.delegate = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidUnload
{
    [super viewDidUnload];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:UIKeyboardWillChangeFrameNotification object:nil];
    self.unloadedSearchText = self.searchBar.text;
    self.searchBar.delegate = nil;
    self.searchBar = nil;
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    [self.searchBar resignFirstResponder];
}

- (void)keyboardChanged:(NSNotification *)notification
{
    if (![self.searchBar isFirstResponder] && self.tableView.contentInset.bottom == 0.0) {
        return;
    }
    CGRect keyboard = [[notification.userInfo objectForKey:UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGFloat bottom = RMSearchKeyboardBottomInset(self.view, keyboard);
    self.tableView.contentInset = UIEdgeInsetsMake(0.0, 0.0, bottom, 0.0);
    self.tableView.scrollIndicatorInsets = self.tableView.contentInset;
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar
{
    [searchBar resignFirstResponder];
}

@end

static BOOL RMBusMatchesWords(NSString *name, NSArray *words)
{
    for (NSString *word in words) {
        if (word.length && [name rangeOfString:word options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location == NSNotFound) {
            return NO;
        }
    }
    return YES;
}

static UIActionSheet *RMBusDirectionSheet(NSArray *groups, id<UIActionSheetDelegate> delegate)
{
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:@"Choose Direction" delegate:delegate
        cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    for (NSDictionary *group in groups) {
        [sheet addButtonWithTitle:[group objectForKey:@"terminal"]];
    }
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:@"Cancel"];
    return sheet;
}

@interface RMBusRouteViewController : RMBusSearchTable <UIActionSheetDelegate>
@property (nonatomic, strong) RMBusRoute *route;
@property (nonatomic, copy) NSArray *stopGroups;
@property (nonatomic, copy) NSArray *visibleStops;
@property (nonatomic) NSUInteger directionIndex;
- (instancetype)initWithRoute:(RMBusRoute *)route directionIndex:(NSUInteger)directionIndex;
@end

@implementation RMBusRouteViewController

- (instancetype)initWithRoute:(RMBusRoute *)route directionIndex:(NSUInteger)directionIndex
{
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        self.title = route.code;
        self.route = route;
        self.stopGroups = [route stopGroups];
        self.directionIndex = directionIndex < self.stopGroups.count ? directionIndex : 0;
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    [self addSearchBarWithPlaceholder:@"Find a stop by street or number"];
    UIBarButtonItem *map = [[UIBarButtonItem alloc] initWithTitle:@"Map" style:UIBarButtonItemStyleBordered
        target:self action:@selector(showOnMap)];
    if (self.stopGroups.count > 1) {
        UIBarButtonItem *direction = [[UIBarButtonItem alloc] initWithTitle:@"Direction" style:UIBarButtonItemStyleBordered
            target:self action:@selector(chooseDirection:)];
        self.navigationItem.rightBarButtonItems = @[map, direction];
    } else {
        self.navigationItem.rightBarButtonItem = map;
    }
    [self filterStops];
}

- (NSDictionary *)currentGroup
{
    return self.stopGroups.count ? [self.stopGroups objectAtIndex:self.directionIndex] : nil;
}

- (void)filterStops
{
    NSArray *words = [self.searchBar.text componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSMutableArray *stops = [NSMutableArray array];
    for (NSArray *stop in [[self currentGroup] objectForKey:@"stops"]) {
        NSString *searchable = [NSString stringWithFormat:@"%@ %@", [stop objectAtIndex:1], [stop objectAtIndex:0]];
        if (RMBusMatchesWords(searchable, words)) {
            [stops addObject:stop];
        }
    }
    self.visibleStops = stops;
    [self.tableView reloadData];
    [self.tableView setContentOffset:CGPointZero animated:NO];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)text
{
    [self filterStops];
}

- (void)chooseDirection:(UIBarButtonItem *)item
{
    [self.searchBar resignFirstResponder];
    UIActionSheet *sheet = RMBusDirectionSheet(self.stopGroups, self);
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
        [sheet showFromBarButtonItem:item animated:YES];
    } else {
        [sheet showFromTabBar:self.tabBarController.tabBar];
    }
}

- (void)actionSheet:(UIActionSheet *)actionSheet clickedButtonAtIndex:(NSInteger)buttonIndex
{
    if ((NSUInteger)buttonIndex < self.stopGroups.count) {
        self.directionIndex = (NSUInteger)buttonIndex;
        [self filterStops];
    }
}

- (void)showOnMap
{
    RMBusViewController *controller = [self.navigationController.viewControllers objectAtIndex:0];
    [controller showRoute:self.route directionIndex:self.directionIndex];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    if (!self.searchBar.text.length) {
        NSIndexPath *favoritePath = [NSIndexPath indexPathForRow:1 inSection:0];
        [self updateFavoriteCell:[self.tableView cellForRowAtIndexPath:favoritePath]];
    }
}

- (void)updateFavoriteCell:(UITableViewCell *)cell
{
    BOOL favorite = RMBusRouteIsFavorite(self.route);
    cell.textLabel.text = favorite ? @"Remove Route from Favorites" : @"Add Route to Favorites";
    cell.accessoryType = favorite ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return section == 0 ? (self.searchBar.text.length ? 0 : 2) : MAX(1, self.visibleStops.count);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    NSString *terminal = [[self currentGroup] objectForKey:@"terminal"];
    return section == 1 && terminal ? [NSString stringWithFormat:@"Toward %@", terminal] : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"BusStop"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"BusStop"];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:15.0];
        cell.textLabel.adjustsFontSizeToFitWidth = YES;
    }
    cell.selectionStyle = UITableViewCellSelectionStyleGray;
    if (indexPath.section != 0) {
        NSArray *stop = self.visibleStops.count ? [self.visibleStops objectAtIndex:indexPath.row] : nil;
        cell.textLabel.text = stop ? [stop objectAtIndex:1] : @"No matching stops";
        cell.accessoryType = stop ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
        cell.selectionStyle = stop ? UITableViewCellSelectionStyleGray : UITableViewCellSelectionStyleNone;
    } else if (indexPath.row == 1) {
        [self updateFavoriteCell:cell];
    } else {
        cell.textLabel.text = self.route.name;
        cell.accessoryType = UITableViewCellAccessoryNone;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    return cell;
}

- (NSIndexPath *)tableView:(UITableView *)tableView willSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    BOOL selectable = indexPath.section == 0 ? indexPath.row == 1 : self.visibleStops.count > 0;
    return selectable ? indexPath : nil;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        RMToggleFavoriteRoute(RMBusFavoriteID(self.route.routeID));
        [self updateFavoriteCell:[tableView cellForRowAtIndexPath:indexPath]];
        return;
    }
    RMBusStopViewController *stop = [[RMBusStopViewController alloc] initWithRoute:self.route
        stop:[self.visibleStops objectAtIndex:indexPath.row] group:[self currentGroup]];
    [self.navigationController pushViewController:stop animated:YES];
}

@end

@interface RMBusStopServicesController : RMTableViewController
@property (nonatomic, strong) RMBusMapStop *stop;
@property (nonatomic, copy) NSArray *directions;
- (instancetype)initWithStop:(RMBusMapStop *)stop directions:(NSArray *)directions;
@end

@implementation RMBusStopServicesController

- (instancetype)initWithStop:(RMBusMapStop *)stop directions:(NSArray *)directions
{
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        self.title = @"Bus Stop";
        self.stop = stop;
        self.directions = directions;
    }
    return self;
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    self.tableView.rowHeight = 64.0;
    [self.tableView reloadData];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    return self.stop.title;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    return @"Tap a route to see arrivals or save this stop. The Route star saves the bus route.";
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return self.directions.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"BusStopService"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"BusStopService"];
        cell.selectionStyle = UITableViewCellSelectionStyleGray;
        cell.textLabel.font = [UIFont boldSystemFontOfSize:15.0];
        cell.textLabel.numberOfLines = 2;
    }
    NSDictionary *direction = [self.directions objectAtIndex:indexPath.row];
    RMBusRoute *route = [direction objectForKey:@"route"];
    cell.textLabel.text = RMBusDirectionLabel([direction objectForKey:@"terminal"]);
    NSString *travel = RMBusTravelDirection(route, direction, [self.stop.stop objectAtIndex:0]);
    cell.detailTextLabel.text = travel.length ? [NSString stringWithFormat:@"%@ · %@", route.code, travel] : route.code;
    [RMBusFavoriteButton showForRoute:route inCell:cell labeled:YES];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *direction = [self.directions objectAtIndex:indexPath.row];
    RMBusStopViewController *arrivals = [[RMBusStopViewController alloc] initWithRoute:[direction objectForKey:@"route"]
        stop:self.stop.stop group:direction];
    [self.navigationController pushViewController:arrivals animated:YES];
}

@end

@interface RMBusRouteListController : RMBusSearchTable
@property (nonatomic, copy) NSArray *routes;
@property (nonatomic, copy) NSArray *results;
- (instancetype)initWithNearbyRoutes:(NSArray *)nearby;
@end

@implementation RMBusRouteListController

- (instancetype)initWithNearbyRoutes:(NSArray *)nearby
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = nearby ? @"Routes Here" : @"Routes";
        self.routes = nearby ?: RMBusRoutes();
    }
    return self;
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.results = self.routes;
    self.tableView.rowHeight = 48.0;
    self.tableView.tableFooterView = [[UIView alloc] initWithFrame:CGRectZero];
    [self addSearchBarWithPlaceholder:@"Route number or name"];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)text
{
    NSArray *words = [text componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSMutableArray *matches = [NSMutableArray array];
    for (RMBusRoute *route in self.routes) {
        if (RMBusMatchesWords(route.searchText, words)) {
            [matches addObject:route];
        }
    }
    self.results = matches;
    [self.tableView reloadData];
    [self.tableView setContentOffset:CGPointZero animated:NO];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return MAX(1, self.results.count);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"BusRoute"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"BusRoute"];
    }
    RMBusRoute *route = self.results.count ? [self.results objectAtIndex:indexPath.row] : nil;
    cell.imageView.image = RMBusRouteBadgeImage(route);
    cell.textLabel.font = [UIFont boldSystemFontOfSize:15.0];
    cell.textLabel.text = route ? route.name : @"No matching routes";
    cell.accessibilityLabel = route ? [NSString stringWithFormat:@"%@, %@", route.code, route.name] : nil;
    cell.selectionStyle = route ? UITableViewCellSelectionStyleGray : UITableViewCellSelectionStyleNone;
    [RMBusFavoriteButton showForRoute:route inCell:cell labeled:NO];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.results.count && self.navigationController.topViewController == self) {
        RMBusRoute *route = [self.results objectAtIndex:indexPath.row];
        [self.searchBar resignFirstResponder];
        [self.navigationController pushViewController:[[RMBusRouteViewController alloc] initWithRoute:route directionIndex:0] animated:YES];
    }
}

@end

@implementation RMBusViewController {
    RMTransitMapView *_mapView;
    RMBusNearbyPanel *_nearbyPanel;
    RMBusRoute *_focusedRoute;
    NSArray *_directionGroups;
    NSUInteger _directionIndex;
    BOOL _needsFit;
    BOOL _mapVisible;
    UIButton *_locationButton;
    RMMapLocationRequest *_locationRequest;
    BOOL _attemptedStartupLocation;
    BOOL _interactedWithMap;
}

- (instancetype)init
{
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        self.title = @"Bus";
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applicationDidEnterBackground:)
            name:UIApplicationDidEnterBackgroundNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applicationDidBecomeActive:)
            name:UIApplicationDidBecomeActiveNotification object:nil];
    }
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_locationRequest cancel];
    _nearbyPanel.active = NO;
}

- (void)loadView
{
    self.view = [[UIView alloc] initWithFrame:CGRectZero];
    self.view.clipsToBounds = YES;
    _mapView = [[RMTransitMapView alloc] initWithFrame:CGRectZero busMode:YES];
    _mapView.delegate = self;
    [self.view addSubview:_mapView];
    _locationButton = RMMapLocationButton(self, @selector(recenterOnUser));
    [self.view addSubview:_locationButton];
    _nearbyPanel = [[RMBusNearbyPanel alloc] initWithFrame:CGRectZero];
    __weak RMBusViewController *weakSelf = self;
    _nearbyPanel.heightChanged = ^(CGFloat height, BOOL settled) {
        [weakSelf positionLocationButtonForPanelHeight:height];
        if (settled) {
            [weakSelf updateMapExposureForPanelHeight:height];
        }
    };
    _nearbyPanel.openArrivals = ^(RMBusMapStop *stop, NSDictionary *direction) {
        [weakSelf showArrivalsForStop:stop route:[direction objectForKey:@"route"] direction:direction];
    };
    [self.view addSubview:_nearbyPanel];
    _needsFit = YES;
    [self updateMapControls];
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    BOOL resized = !CGSizeEqualToSize(_mapView.bounds.size, self.view.bounds.size);
    CGSize size = self.view.bounds.size;
    CGFloat height = size.height;
    BOOL tabletResize = resized && UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad;
    if (!tabletResize) {
        _mapView.frame = self.view.bounds;
    }
    if (tabletResize || !_nearbyPanel.isResizing) {
        CGFloat panelHeight = [_nearbyPanel layoutInContainerSize:size];
        if (tabletResize) {
            [_mapView layoutForTabletWithFrame:self.view.bounds exposedHeight:MAX(0.0, height - panelHeight)];
        } else {
            [self updateMapExposureForPanelHeight:panelHeight];
        }
        [self positionLocationButtonForPanelHeight:panelHeight];
    }
    if (_needsFit && height > 0.0 && _mapView.bounds.size.width > 0.0) {
        _needsFit = NO;
        [self fitBusMap];
    } else if (resized) {
        [self transitMapViewDidMove:_mapView];
    }
}

- (void)positionLocationButtonForPanelHeight:(CGFloat)panelHeight
{
    CGFloat exposed = MAX(0.0, self.view.bounds.size.height - panelHeight);
    CGFloat inset = 8.0;
    _locationButton.frame = CGRectMake(inset, MAX(inset, exposed - RMLocationButtonSize - inset),
                                       RMLocationButtonSize, RMLocationButtonSize);
    _locationButton.hidden = exposed < RMLocationButtonSize + 2.0 * inset;
}

- (void)updateMapExposureForPanelHeight:(CGFloat)panelHeight
{
    CGFloat exposed = MAX(0.0, _mapView.bounds.size.height - panelHeight);
    if (_mapView.exposedHeight != exposed) {
        _mapView.exposedHeight = exposed;
        if (!_focusedRoute && !_needsFit) {
            [self updateNearbyStops];
        }
    }
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    _mapVisible = YES;
    _nearbyPanel.mapMoving = NO;
    _nearbyPanel.active = YES;
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    if (_attemptedStartupLocation || _focusedRoute || _interactedWithMap ||
        ![CLLocationManager locationServicesEnabled] ||
        [CLLocationManager authorizationStatus] != kCLAuthorizationStatusAuthorized) {
        return;
    }
    _attemptedStartupLocation = YES;
    _locationRequest = [[RMMapLocationRequest alloc] init];
    __weak RMBusViewController *weakSelf = self;
    [_locationRequest startUsingCachedLocation:YES completion:^(CLLocation *fix, __unused NSString *message) {
        RMBusViewController *controller = weakSelf;
        if (fix && controller && !controller->_interactedWithMap && !controller->_focusedRoute) {
            [controller centerOnLocation:fix interactive:NO];
        }
    }];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    _mapVisible = NO;
    _nearbyPanel.active = NO;
    [self stopLocating];
}

- (void)viewDidUnload
{
    [super viewDidUnload];
    _mapView.delegate = nil;
    _nearbyPanel.active = NO;
    _mapView = nil;
    _nearbyPanel = nil;
    _locationButton = nil;
}

- (void)didReceiveMemoryWarning
{
    [super didReceiveMemoryWarning];
    [_mapView discardCachedMapDetails];
    if ([self isViewLoaded] && !self.view.window) {
        _mapView.delegate = nil;
        _mapView = nil;
        _locationButton = nil;
        _nearbyPanel.active = NO;
        _nearbyPanel = nil;
        self.view = nil;
    }
}

- (void)fitBusMap
{
    MKMapRect area = _focusedRoute ? RMBusMapRouteRange(_focusedRoute).bounds : RMBusMapBounds();
    CGFloat covered = _mapView.exposedHeight > 0.0 ? _mapView.bounds.size.height - _mapView.exposedHeight :
        RMPanelHeight(RMPanelPositionPartial, _mapView.bounds.size.height);
    [_mapView fitMapRect:area edgePadding:UIEdgeInsetsMake(28.0, 22.0, 28.0 + covered, 22.0)];
}

- (void)updateMapControls
{
    self.navigationItem.title = _focusedRoute ? _focusedRoute.code : @"Bus";
    self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Map"
        style:UIBarButtonItemStyleBordered target:nil action:NULL];
    self.navigationItem.leftBarButtonItem = _focusedRoute ? [[UIBarButtonItem alloc] initWithTitle:@"All Buses"
        style:UIBarButtonItemStyleBordered target:self action:@selector(clearFocus)] : [[UIBarButtonItem alloc] initWithTitle:@"Favorite Stops"
        style:UIBarButtonItemStyleBordered target:self action:@selector(showFavoriteStops)];
    if (_focusedRoute) {
        UIBarButtonItem *stops = [[UIBarButtonItem alloc] initWithTitle:@"Stops" style:UIBarButtonItemStyleBordered
            target:self action:@selector(showStops)];
        if (_directionGroups.count > 1) {
            UIBarButtonItem *direction = [[UIBarButtonItem alloc] initWithTitle:@"Direction" style:UIBarButtonItemStyleBordered
                target:self action:@selector(chooseDirection:)];
            self.navigationItem.rightBarButtonItems = @[stops, direction];
        } else {
            self.navigationItem.rightBarButtonItems = @[stops];
        }
    } else {
        self.navigationItem.rightBarButtonItems = @[[[UIBarButtonItem alloc] initWithTitle:@"Routes"
            style:UIBarButtonItemStyleBordered target:self action:@selector(showRoutes)]];
    }
    _mapView.busRoute = _focusedRoute;
    _nearbyPanel.focusedRoute = _focusedRoute;
    [self updateBusStops];
}

- (void)updateBusStops
{
    if (!_focusedRoute) {
        [self updateNearbyStops];
        return;
    }
    NSDictionary *group = _directionGroups.count ? [_directionGroups objectAtIndex:_directionIndex] : nil;
    NSMutableArray *annotations = [NSMutableArray array];
    for (NSArray *stop in [group objectForKey:@"stops"]) {
        if (stop.count < 4) {
            continue;
        }
        RMBusMapStop *annotation = [[RMBusMapStop alloc] init];
        annotation.stop = stop;
        annotation.title = [stop objectAtIndex:1];
        annotation.subtitle = [NSString stringWithFormat:@"%@ toward %@", _focusedRoute.code, [group objectForKey:@"terminal"]];
        annotation.focusedDirection = group;
        annotation.coordinate = CLLocationCoordinate2DMake([[stop objectAtIndex:2] doubleValue], [[stop objectAtIndex:3] doubleValue]);
        [annotations addObject:annotation];
    }
    _mapView.stationCandidates = annotations;
}

- (void)updateNearbyStops
{
    if (_mapView) {
        _mapView.stationCandidates = RMBusNearbyStops([_mapView nearbyBusStopMapRect]);
    }
}

- (void)updateNearbyArrivals
{
    if (!_needsFit && _mapView.bounds.size.height > 0.0) {
        CGFloat height = _mapView.bounds.size.height;
        CGFloat exposed = _mapView.exposedHeight > 0.0 ? _mapView.exposedHeight :
            height - RMPanelHeight(RMPanelPositionPartial, height);
        CGPoint center = CGPointMake(CGRectGetMidX(_mapView.bounds), exposed / 2.0);
        [_nearbyPanel showNearCoordinate:[_mapView coordinateAtPoint:center]];
    }
}

- (void)showRoute:(RMBusRoute *)route directionIndex:(NSUInteger)directionIndex
{
    [self focusRoute:route directionIndex:directionIndex];
    _needsFit = YES;
    [self.view setNeedsLayout];
    [self.navigationController popToRootViewControllerAnimated:YES];
}

- (void)focusRoute:(RMBusRoute *)route directionIndex:(NSUInteger)directionIndex
{
    _focusedRoute = route;
    _directionGroups = [route stopGroups];
    _directionIndex = directionIndex < _directionGroups.count ? directionIndex : 0;
    [self updateMapControls];
}

- (void)clearFocus
{
    [self focusRoute:nil directionIndex:0];
    [self fitBusMap];
}

- (void)showFavoriteStops
{
    RMBusFavoriteStopsController *favorites = [[RMBusFavoriteStopsController alloc] initWithStyle:UITableViewStyleGrouped];
    favorites.title = @"Favorite Stops";
    [self.navigationController pushViewController:favorites animated:YES];
}

- (void)showRoutes
{
    RMBusRouteListController *routes = [[RMBusRouteListController alloc] initWithNearbyRoutes:nil];
    [self.navigationController pushViewController:routes animated:YES];
}

- (void)showStops
{
    RMBusRouteViewController *stops = [[RMBusRouteViewController alloc] initWithRoute:_focusedRoute directionIndex:_directionIndex];
    [self.navigationController pushViewController:stops animated:YES];
}

- (void)chooseDirection:(UIBarButtonItem *)item
{
    UIActionSheet *sheet = RMBusDirectionSheet(_directionGroups, self);
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
        [sheet showFromBarButtonItem:item animated:YES];
    } else {
        [sheet showFromTabBar:self.tabBarController.tabBar];
    }
}

- (void)actionSheet:(UIActionSheet *)actionSheet clickedButtonAtIndex:(NSInteger)buttonIndex
{
    if ((NSUInteger)buttonIndex < _directionGroups.count) {
        _directionIndex = (NSUInteger)buttonIndex;
        [self updateBusStops];
    }
}

- (void)recenterOnUser
{
    _interactedWithMap = YES;
    _locationButton.enabled = NO;
    _locationButton.accessibilityValue = @"Locating";
    if (!_locationRequest) {
        _locationRequest = [[RMMapLocationRequest alloc] init];
    }
    __weak RMBusViewController *weakSelf = self;
    [_locationRequest startUsingCachedLocation:YES completion:^(CLLocation *fix, NSString *message) {
        RMBusViewController *controller = weakSelf;
        [controller stopLocating];
        if (fix) {
            [controller centerOnLocation:fix interactive:YES];
        } else if (controller) {
            RMShowMapLocationMessage(message);
        }
    }];
}

- (void)stopLocating
{
    [_locationRequest cancel];
    _locationButton.enabled = YES;
    _locationButton.accessibilityValue = nil;
}

- (void)applicationDidEnterBackground:(NSNotification *)notification
{
    [self stopLocating];
    _nearbyPanel.active = NO;
}

- (void)applicationDidBecomeActive:(NSNotification *)notification
{
    if (_mapVisible) {
        _nearbyPanel.mapMoving = NO;
        _nearbyPanel.active = YES;
    }
}

- (void)centerOnLocation:(CLLocation *)fix interactive:(BOOL)interactive
{
    MKMapPoint point = MKMapPointForCoordinate(fix.coordinate);
    MKMapRect network = RMBusMapBounds();
    if (!MKMapRectContainsPoint(MKMapRectInset(network, -0.15 * network.size.width, -0.15 * network.size.height), point)) {
        if (interactive) {
            RMShowMapLocationMessage(@"You are outside the New York bus map area.");
        }
        return;
    }
    [_mapView showUserLocation:fix.coordinate];
    double radius = MAX(450.0, fix.horizontalAccuracy) * MKMapPointsPerMeterAtLatitude(fix.coordinate.latitude);
    MKMapRect area = MKMapRectMake(point.x - radius, point.y - radius, 2.0 * radius, 2.0 * radius);
    CGFloat covered = _mapView.bounds.size.height - _mapView.exposedHeight;
    [_mapView fitMapRect:area edgePadding:UIEdgeInsetsMake(16.0, 16.0, 16.0 + covered, 16.0)];
}

- (void)transitMapViewWillInteract:(RMTransitMapView *)mapView
{
    _interactedWithMap = YES;
    _nearbyPanel.mapMoving = YES;
}

- (void)transitMapViewDidMove:(RMTransitMapView *)mapView
{
    _nearbyPanel.mapMoving = NO;
    if (!_focusedRoute) {
        [self updateNearbyStops];
    }
    [self updateNearbyArrivals];
}
- (void)transitMapView:(RMTransitMapView *)mapView didSelectStation:(MKPointAnnotation *)station { }

- (void)transitMapView:(RMTransitMapView *)mapView didTapBusRoutes:(NSArray *)routes
{
    if (routes.count == 1) {
        [self focusRoute:[routes objectAtIndex:0] directionIndex:0];
    } else {
        RMBusRouteListController *choices = [[RMBusRouteListController alloc] initWithNearbyRoutes:routes];
        [self.navigationController pushViewController:choices animated:YES];
    }
}

- (void)transitMapView:(RMTransitMapView *)mapView openStation:(MKPointAnnotation *)station
{
    if (![station isKindOfClass:[RMBusMapStop class]] ||
        self.navigationController.topViewController != self) {
        return;
    }
    RMBusMapStop *annotation = (RMBusMapStop *)station;
    RMBusRoute *route = _focusedRoute;
    NSDictionary *direction;
    if (route) {
        direction = [_directionGroups objectAtIndex:_directionIndex];
    } else {
        NSArray *directions = [annotation routeDirections];
        if (directions.count > 1) {
            RMBusStopServicesController *services = [[RMBusStopServicesController alloc] initWithStop:annotation directions:directions];
            [self.navigationController pushViewController:services animated:YES];
            return;
        }
        direction = directions.count ? [directions objectAtIndex:0] : nil;
        route = [direction objectForKey:@"route"];
        if (!route) {
            return;
        }
    }
    [self showArrivalsForStop:annotation route:route direction:direction];
}

- (void)showArrivalsForStop:(RMBusMapStop *)stop route:(RMBusRoute *)route direction:(NSDictionary *)direction
{
    if (self.navigationController.topViewController != self) {
        return;
    }
    RMBusStopViewController *arrivals = [[RMBusStopViewController alloc] initWithRoute:route stop:stop.stop group:direction];
    [self.navigationController pushViewController:arrivals animated:YES];
}

@end
