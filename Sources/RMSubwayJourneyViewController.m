#import "RMSubwayJourneyViewController.h"
#import "RMLiveSubwayFeed.h"
#import "RMRouteBulletsView.h"
#import "RMSubwayJourney.h"
#import "RMSubwayStation.h"

static const CGFloat RMTransferRowHeight = 22.0;
static const CGFloat RMStopRowHeight = 47.0;

@interface RMJourneyStopCell : UITableViewCell
@property (nonatomic, strong) UILabel *timing;
@property (nonatomic, strong) UILabel *transferLabel;
@property (nonatomic, strong) UILabel *streetLabel;
@property (nonatomic, strong) RMRouteBulletsView *transfers;
@property (nonatomic, strong) RMRouteBulletsView *streetTransfers;
@end

@implementation RMJourneyStopCell

static UILabel *RMStopLabel(UIColor *color, CGFloat size)
{
    UILabel *label = [[UILabel alloc] init];
    label.textColor = color;
    label.backgroundColor = [UIColor clearColor];
    label.font = [UIFont systemFontOfSize:size];
    return label;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier
{
    self = [super initWithStyle:style reuseIdentifier:identifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.textLabel.font = [UIFont boldSystemFontOfSize:16.0];
        self.timing = RMStopLabel([UIColor darkGrayColor], 14.0);
        self.transferLabel = RMStopLabel([UIColor darkGrayColor], 11.0);
        self.transferLabel.text = @"Transfers";
        self.streetLabel = RMStopLabel([UIColor darkGrayColor], 11.0);
        self.streetLabel.text = @"Street transfers";
        self.transfers = [[RMRouteBulletsView alloc] init];
        self.transfers.preferredBulletSize = 16.0;
        self.streetTransfers = [[RMRouteBulletsView alloc] init];
        self.streetTransfers.preferredBulletSize = 16.0;
        [self.contentView addSubview:self.timing];
        [self.contentView addSubview:self.transferLabel];
        [self.contentView addSubview:self.streetLabel];
        [self.contentView addSubview:self.transfers];
        [self.contentView addSubview:self.streetTransfers];
    }
    return self;
}

- (void)layoutSubviews
{
    [super layoutSubviews];
    CGFloat width = self.contentView.bounds.size.width;
    self.textLabel.frame = CGRectMake(10.0, 4.0, width - 20.0, 21.0);
    self.timing.frame = CGRectMake(10.0, 25.0, width - 20.0, 18.0);
    CGFloat y = RMStopRowHeight - 2.0;
    self.transferLabel.hidden = !self.transfers.lines.count;
    self.streetLabel.hidden = !self.streetTransfers.lines.count;
    self.transfers.hidden = self.transferLabel.hidden;
    self.streetTransfers.hidden = self.streetLabel.hidden;
    if (!self.transfers.hidden) {
        self.transferLabel.frame = CGRectMake(10.0, y, 53.0, 18.0);
        self.transfers.frame = CGRectMake(64.0, y, width - 74.0, 18.0);
        y += RMTransferRowHeight;
    }
    if (!self.streetTransfers.hidden) {
        self.streetLabel.frame = CGRectMake(10.0, y, 79.0, 18.0);
        self.streetTransfers.frame = CGRectMake(90.0, y, width - 100.0, 18.0);
    }
}

@end

@interface RMSubwayJourneyViewController ()
@property (nonatomic, strong) RMSubwayArrival *arrival;
@property (nonatomic, strong) RMSubwayJourney *journey;
@property (nonatomic, copy) NSArray *rows;
@property (nonatomic, copy) NSArray *displayItinerary;
@property (nonatomic) BOOL hasCompleteItinerary;
@property (nonatomic, strong) NSMutableDictionary *reportedStops;
@property (nonatomic, strong) NSMutableDictionary *observations;
@property (nonatomic, strong) NSTimer *refreshTimer;
@property (nonatomic, strong) NSDateFormatter *clockFormat;
@property (nonatomic) NSUInteger generation;
@property (nonatomic) BOOL loading;
@property (nonatomic) BOOL updateFailed;
@property (nonatomic, strong) UIBarButtonItem *currentStopButton;
@end

@implementation RMSubwayJourneyViewController

- (instancetype)initWithArrival:(RMSubwayArrival *)arrival
{
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        self.arrival = arrival;
        NSString *base = RMSubwayBaseLine(arrival.line);
        self.title = [NSString stringWithFormat:@"%@ %@", base,
                      [base isEqualToString:arrival.line] ? @"Train" : @"Express"];
        self.reportedStops = [NSMutableDictionary dictionary];
        self.observations = [NSMutableDictionary dictionary];
        self.clockFormat = [[NSDateFormatter alloc] init];
        self.clockFormat.timeStyle = NSDateFormatterShortStyle;
        self.clockFormat.timeZone = [NSTimeZone timeZoneWithName:@"America/New_York"];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.tableView.allowsSelection = NO;
    [self setManualRefreshAction:@selector(refreshJourney) enabled:YES];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    [self loadJourneyUsingSnapshot:!self.journey];
    self.refreshTimer = [NSTimer scheduledTimerWithTimeInterval:30.0 target:self
        selector:@selector(refreshTimerFired:) userInfo:nil repeats:YES];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    [self.refreshTimer invalidate];
    self.refreshTimer = nil;
    self.generation++;
    self.loading = NO;
    [self endManualRefresh];
}

- (void)refreshTimerFired:(NSTimer *)timer
{
    [self refreshJourney];
}

- (void)refreshJourney
{
    [self loadJourneyUsingSnapshot:NO];
}

- (void)loadJourneyUsingSnapshot:(BOOL)snapshot
{
    if (self.loading) {
        return;
    }
    self.loading = YES;
    NSUInteger generation = ++self.generation;
    __weak RMSubwayJourneyViewController *weakController = self;
    [RMLiveSubwayFeed loadJourneyForTrip:self.arrival.trip useSnapshot:snapshot completion:^(RMSubwayJourney *journey) {
        RMSubwayJourneyViewController *current = weakController;
        if (!current || generation != current.generation) {
            return;
        }
        current.loading = NO;
        if (!journey && snapshot) {
            [current refreshJourney];
            return;
        }
        current.updateFailed = !journey || (current.journey && journey.timestamp < current.journey.timestamp);
        if (!current.updateFailed) {
            [current applyJourney:journey];
        }
        [current updateCurrentStopButton];
        [current endManualRefresh];
        [current.tableView reloadData];
    }];
}

- (void)applyJourney:(RMSubwayJourney *)journey
{
    NSArray *itinerary = journey.itinerary;
    BOOL complete = journey.completeItinerary;
    if (!complete && self.displayItinerary.count) {
        // Retain the earlier full path when a later feed merely drops passed stops.
        NSUInteger index = 0;
        for (NSString *stopID in self.displayItinerary) {
            if (index < itinerary.count && [stopID isEqual:[itinerary objectAtIndex:index]]) {
                index++;
            }
        }
        if (index == itinerary.count) {
            itinerary = self.displayItinerary;
            complete = self.hasCompleteItinerary;
        }
    }
    self.journey = journey;
    self.displayItinerary = itinerary;
    self.hasCompleteItinerary = complete;
    for (RMSubwayJourneyStop *stop in journey.stops) {
        if (stop.skipped || stop.arrival || stop.departure || ![self.reportedStops objectForKey:stop.stopID]) {
            [self.reportedStops setObject:stop forKey:stop.stopID];
        }
    }
    if (journey.positionStop && journey.positionStatus == RMSubwayTrainStopped) {
        NSNumber *old = [self.observations objectForKey:journey.positionStop];
        if (!old || journey.positionTimestamp < old.doubleValue) {
            [self.observations setObject:@(journey.positionTimestamp) forKey:journey.positionStop];
        }
    }
    NSMutableArray *rows = [NSMutableArray arrayWithCapacity:itinerary.count];
    for (NSString *stopID in itinerary) {
        RMSubwayJourneyStop *stop = [self.reportedStops objectForKey:stopID];
        [rows addObject:@{@"stop": stopID,
            @"name": RMSubwayStopName(stopID) ?: @"Unknown station",
            @"transfers": stop.skipped ? @[] : RMSubwayTransferLines(stopID, self.arrival.line, NO),
            @"street": stop.skipped ? @[] : RMSubwayTransferLines(stopID, self.arrival.line, YES)}];
    }
    self.rows = rows;
}

- (NSUInteger)currentStopIndex
{
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (self.updateFailed || !self.journey.positionStop || self.journey.positionTimestamp <= now - 120.0) {
        return NSNotFound;
    }
    return [self.displayItinerary indexOfObject:self.journey.positionStop];
}

- (void)updateCurrentStopButton
{
    BOOL hasPosition = [self currentStopIndex] != NSNotFound;
    if (hasPosition == (self.currentStopButton != nil)) {
        return;
    }
    NSMutableArray *items = [NSMutableArray arrayWithArray:self.navigationItem.rightBarButtonItems ?: @[]];
    if (hasPosition) {
        self.currentStopButton = [[UIBarButtonItem alloc] initWithTitle:@"Current"
            style:UIBarButtonItemStyleBordered target:self action:@selector(scrollToCurrentStop)];
        self.currentStopButton.accessibilityLabel = @"Show current train position";
        [items insertObject:self.currentStopButton atIndex:0];
    } else {
        [items removeObjectIdenticalTo:self.currentStopButton];
        self.currentStopButton = nil;
    }
    self.navigationItem.rightBarButtonItems = items;
}

- (void)scrollToCurrentStop
{
    NSUInteger row = [self currentStopIndex];
    if (row != NSNotFound && row < self.rows.count) {
        [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:1]
                             atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
    }
}

- (NSString *)clockTime:(NSTimeInterval)time
{
    return [self.clockFormat stringFromDate:[NSDate dateWithTimeIntervalSince1970:time]];
}

- (NSString *)positionText
{
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    RMSubwayJourney *journey = self.journey;
    NSString *place = RMSubwayStopName(journey.positionStop);
    if (place && !self.updateFailed && journey.positionTimestamp > now - 120.0) {
        if (journey.positionStatus == RMSubwayTrainStopped) {
            return [NSString stringWithFormat:@"At %@", place];
        }
        return [NSString stringWithFormat:@"%@ %@", journey.positionStatus == RMSubwayTrainIncoming
            ? @"Approaching" : @"En route to", place];
    }
    if (self.updateFailed) {
        return @"Train update unavailable";
    }
    if (!journey) {
        return @"Looking up train…";
    }
    for (RMSubwayJourneyStop *stop in journey.stops) {
        if (!stop.skipped && MAX(stop.arrival, stop.departure) >= now) {
            return [NSString stringWithFormat:@"Next predicted stop: %@", RMSubwayStopName(stop.stopID) ?: @"Unknown station"];
        }
    }
    return @"Train position unavailable";
}

- (NSString *)timingForStop:(NSString *)stopID
{
    RMSubwayJourneyStop *stop = [self.reportedStops objectForKey:stopID];
    if (stop.skipped) {
        return @"Skipped";
    }
    NSTimeInterval time = stop.arrival ?: stop.departure;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (time && time <= now && (stop.arrival ? stop.arrivalCertain : stop.departureCertain)) {
        return [NSString stringWithFormat:@"%@ %@", stop.arrival ? @"Reported arrival" : @"Reported departure",
                                          [self clockTime:time]];
    }
    NSTimeInterval observed = [[self.observations objectForKey:stopID] doubleValue];
    if (observed) {
        return [NSString stringWithFormat:@"Seen stopped at %@", [self clockTime:observed]];
    }
    if (!time) {
        return @"Time unavailable";
    }
    NSString *clock = [self clockTime:time];
    if (time < now) {
        return [NSString stringWithFormat:@"%@ %@", stop.arrival ? @"Earlier arrival estimate" : @"Earlier departure estimate", clock];
    }
    if (self.updateFailed || self.journey.timestamp <= now - 120.0) {
        return [NSString stringWithFormat:@"Last estimate %@", clock];
    }
    return [NSString stringWithFormat:@"%@ %@", stop.arrival ? @"Expected arrival" : @"Expected departure", clock];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return self.rows.count ? 2 : 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return section == 0 ? 1 : self.rows.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    return section == 0 ? @"Train Position" : @"Stops";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    if (section == 0 && self.updateFailed) {
        return @"Pull to refresh.";
    }
    if (section == 1 && !self.hasCompleteItinerary) {
        return @"The feed provides only part of this trip.";
    }
    return nil;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.section == 0) {
        return 64.0;
    }
    NSDictionary *row = [self.rows objectAtIndex:indexPath.row];
    return RMStopRowHeight + ([[row objectForKey:@"transfers"] count] ? RMTransferRowHeight : 0.0)
                           + ([[row objectForKey:@"street"] count] ? RMTransferRowHeight : 0.0);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.section == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Position"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"Position"];
            cell.textLabel.font = [UIFont boldSystemFontOfSize:15.0];
            cell.textLabel.numberOfLines = 2;
        }
        cell.imageView.image = RMRouteBulletImage(self.arrival.line);
        cell.textLabel.text = [self positionText];
        cell.detailTextLabel.text = self.arrival.destination;
        return cell;
    }
    RMJourneyStopCell *cell = (RMJourneyStopCell *)[tableView dequeueReusableCellWithIdentifier:@"Stop"];
    if (!cell) {
        cell = [[RMJourneyStopCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"Stop"];
    }
    NSDictionary *row = [self.rows objectAtIndex:indexPath.row];
    NSString *stopID = [row objectForKey:@"stop"];
    cell.textLabel.text = [row objectForKey:@"name"];
    cell.textLabel.textColor = [self currentStopIndex] == (NSUInteger)indexPath.row
        ? [UIColor colorWithRed:0.16 green:0.26 blue:0.43 alpha:1.0] : [UIColor blackColor];
    cell.timing.text = [self timingForStop:stopID];
    cell.transfers.lines = [row objectForKey:@"transfers"];
    cell.streetTransfers.lines = [row objectForKey:@"street"];
    NSMutableArray *accessibility = [NSMutableArray arrayWithObjects:cell.textLabel.text, cell.timing.text, nil];
    if (cell.transfers.lines.count) {
        [accessibility addObject:[NSString stringWithFormat:@"Transfers: %@", [cell.transfers.lines componentsJoinedByString:@", "]]];
    }
    if (cell.streetTransfers.lines.count) {
        [accessibility addObject:[NSString stringWithFormat:@"Street transfers: %@", [cell.streetTransfers.lines componentsJoinedByString:@", "]]];
    }
    cell.accessibilityLabel = [accessibility componentsJoinedByString:@". "];
    [cell setNeedsLayout];
    return cell;
}

@end
