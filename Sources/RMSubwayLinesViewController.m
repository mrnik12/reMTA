#import "RMSubwayLinesViewController.h"
#import "RMRouteBulletsView.h"
#import "RMRouteFavorites.h"
#import "RMStationDetailsViewController.h"
#import "RMStationListCell.h"
#import "RMSubwayStation.h"
#import "RMTransitMap.h"

static const NSInteger RMLineFavoriteRow = 1;

@interface RMLineStationsViewController : UITableViewController
@property (nonatomic, strong) RMTransitLine *line;
@property (nonatomic, copy) RMTransitLineSelection selection;
@property (nonatomic, copy) NSArray *boroughs;
@property (nonatomic, copy) NSArray *stationGroups;
- (instancetype)initWithLine:(RMTransitLine *)line selection:(RMTransitLineSelection)selection;
@end

@implementation RMLineStationsViewController

- (instancetype)initWithLine:(RMTransitLine *)line selection:(RMTransitLineSelection)selection
{
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        self.title = [NSString stringWithFormat:@"%@ Stations", line.bullet];
        self.line = line;
        self.selection = selection;

        NSArray *order = @[@"Bronx", @"Manhattan", @"Queens", @"Brooklyn", @"Staten Island"];
        NSMutableDictionary *byBorough = [NSMutableDictionary dictionary];
        for (RMSubwayStation *station in RMSubwayStations()) {
            if ([line.stationIDs containsObject:station.complexID]) {
                NSMutableArray *group = [byBorough objectForKey:station.borough];
                if (!group) {
                    group = [NSMutableArray array];
                    [byBorough setObject:group forKey:station.borough];
                }
                [group addObject:station];
            }
        }
        NSMutableArray *boroughs = [NSMutableArray array];
        NSMutableArray *groups = [NSMutableArray array];
        for (NSString *borough in order) {
            NSArray *group = [byBorough objectForKey:borough];
            if (group.count) {
                [boroughs addObject:borough];
                [groups addObject:group];
            }
        }
        self.boroughs = boroughs;
        self.stationGroups = groups;
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.tableView.rowHeight = 48.0;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Map"
        style:UIBarButtonItemStyleBordered target:self action:@selector(showOnMap)];
    self.navigationItem.rightBarButtonItem.accessibilityLabel = @"Show this line on the map";
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    NSIndexPath *favoritePath = [NSIndexPath indexPathForRow:RMLineFavoriteRow inSection:0];
    [self updateFavoriteCell:[self.tableView cellForRowAtIndexPath:favoritePath]];
}

- (void)updateFavoriteCell:(UITableViewCell *)cell
{
    BOOL favorite = [RMFavoriteRoutes() containsObject:RMSubwayFavoriteID(self.line.routeID)];
    cell.textLabel.text = favorite ? @"Remove from Favorites" : @"Add to Favorites";
    cell.accessoryType = favorite ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
}

- (void)showOnMap
{
    self.selection(self.line);
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return 1 + self.stationGroups.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return section == 0 ? 2 : [[self.stationGroups objectAtIndex:section - 1] count];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    return section == 0 ? nil : [self.boroughs objectAtIndex:section - 1];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    return section == 0 ? @"Stops vary by train and time of day." : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.section == 0) {
        if (indexPath.row == RMLineFavoriteRow) {
            UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"LineFavorite"];
            if (!cell) {
                cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"LineFavorite"];
                cell.textLabel.font = [UIFont boldSystemFontOfSize:15.0];
                cell.selectionStyle = UITableViewCellSelectionStyleGray;
                cell.accessibilityTraits = UIAccessibilityTraitButton;
            }
            [self updateFavoriteCell:cell];
            return cell;
        }
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"LineName"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"LineName"];
            cell.textLabel.font = [UIFont boldSystemFontOfSize:15.0];
            cell.textLabel.adjustsFontSizeToFitWidth = YES;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        cell.imageView.image = RMRouteBulletImage(self.line.bullet);
        cell.textLabel.text = self.line.name;
        return cell;
    }
    RMStationListCell *cell = (RMStationListCell *)[tableView dequeueReusableCellWithIdentifier:@"Station"];
    if (!cell) {
        cell = [[RMStationListCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"Station"];
    }
    NSArray *group = [self.stationGroups objectAtIndex:indexPath.section - 1];
    [cell displayStation:[group objectAtIndex:indexPath.row] showBorough:NO];
    return cell;
}

- (NSIndexPath *)tableView:(UITableView *)tableView willSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    return indexPath.section || indexPath.row == RMLineFavoriteRow ? indexPath : nil;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0 && indexPath.row == RMLineFavoriteRow) {
        RMToggleFavoriteRoute(RMSubwayFavoriteID(self.line.routeID));
        [self updateFavoriteCell:[tableView cellForRowAtIndexPath:indexPath]];
        return;
    }
    if (indexPath.section > 0 && self.navigationController.topViewController == self) {
        NSArray *group = [self.stationGroups objectAtIndex:indexPath.section - 1];
        RMStationDetailsViewController *details = [[RMStationDetailsViewController alloc]
            initWithStation:[group objectAtIndex:indexPath.row]];
        [self.navigationController pushViewController:details animated:YES];
    }
}

@end

@interface RMSubwayLinesViewController ()
@property (nonatomic, copy) RMTransitLineSelection selection;
@property (nonatomic, copy) NSArray *lines;
@end

@implementation RMSubwayLinesViewController

- (instancetype)initWithSelection:(RMTransitLineSelection)selection
{
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        self.title = @"Subway Lines";
        self.selection = selection;
        self.lines = RMTransitLines();
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.tableView.rowHeight = 48.0;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return section == 0 ? 1 : self.lines.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.section == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"AllLines"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"AllLines"];
            cell.textLabel.text = @"Show All Lines on Map";
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
        return cell;
    }
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Line"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"Line"];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:15.0];
        cell.textLabel.adjustsFontSizeToFitWidth = YES;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    RMTransitLine *line = [self.lines objectAtIndex:indexPath.row];
    cell.imageView.image = RMRouteBulletImage(line.bullet);
    cell.textLabel.text = line.name;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu stations", (unsigned long)line.stationIDs.count];
    cell.accessibilityLabel = [NSString stringWithFormat:@"%@, %@", line.bullet, line.name];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.navigationController.topViewController != self) {
        return;
    }
    if (indexPath.section == 0) {
        self.selection(nil);
    } else {
        RMTransitLine *line = [self.lines objectAtIndex:indexPath.row];
        RMLineStationsViewController *stations = [[RMLineStationsViewController alloc] initWithLine:line selection:self.selection];
        [self.navigationController pushViewController:stations animated:YES];
    }
}

@end
