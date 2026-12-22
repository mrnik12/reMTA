#import "RMStationSearchViewController.h"
#import "RMStationDetailsViewController.h"
#import "RMStationListCell.h"
#import "RMSearchKeyboard.h"
#import "RMSubwayStation.h"

@interface RMStationSearchViewController () <UISearchBarDelegate>
@property (nonatomic, strong) UISearchBar *stationSearchBar;
@property (nonatomic, copy) NSArray *results;
@property (nonatomic, copy) NSString *unloadedSearchText;
@property (nonatomic) BOOL focusedSearch;
@end

@implementation RMStationSearchViewController

- (instancetype)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = @"Find a Station";
        self.results = RMSubwayStations();
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.tableView.rowHeight = 48.0;
    self.tableView.tableFooterView = [[UIView alloc] initWithFrame:(CGRect){0}];
    self.stationSearchBar = [[UISearchBar alloc] initWithFrame:CGRectMake(0.0, 0.0, self.view.bounds.size.width, 44.0)];
    self.stationSearchBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.stationSearchBar.placeholder = @"Station name";
    self.stationSearchBar.text = self.unloadedSearchText;
    self.unloadedSearchText = nil;
    self.stationSearchBar.autocorrectionType = UITextAutocorrectionTypeNo;
    self.stationSearchBar.delegate = self;
    self.tableView.tableHeaderView = self.stationSearchBar;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(keyboardChanged:)
        name:UIKeyboardWillChangeFrameNotification object:nil];
}

- (void)dealloc
{
    _stationSearchBar.delegate = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidUnload
{
    [super viewDidUnload];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:UIKeyboardWillChangeFrameNotification object:nil];
    self.unloadedSearchText = self.stationSearchBar.text;
    self.stationSearchBar.delegate = nil;
    self.stationSearchBar = nil;
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    if (!self.focusedSearch) {
        self.focusedSearch = YES;
        [self.stationSearchBar becomeFirstResponder];
    }
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    [self.stationSearchBar resignFirstResponder];
}

- (void)keyboardChanged:(NSNotification *)notification
{
    CGRect keyboard = [[[notification userInfo] objectForKey:UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGFloat bottom = RMSearchKeyboardBottomInset(self.view, keyboard);
    UIEdgeInsets insets = UIEdgeInsetsMake(0.0, 0.0, bottom, 0.0);
    self.tableView.contentInset = insets;
    self.tableView.scrollIndicatorInsets = insets;
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)text
{
    NSMutableArray *prefixes = [NSMutableArray array];
    for (NSString *word in [RMStationSearchText(text) componentsSeparatedByString:@" "]) {
        if (word.length) {
            [prefixes addObject:[@" " stringByAppendingString:word]];
        }
    }
    if (!prefixes.count) {
        self.results = RMSubwayStations();
    } else {
        NSMutableArray *matches = [NSMutableArray array];
        for (RMSubwayStation *station in RMSubwayStations()) {
            NSString *searchable = [@" " stringByAppendingString:station.searchText];
            BOOL matchesAll = YES;
            for (NSString *prefix in prefixes) {
                if ([searchable rangeOfString:prefix].location == NSNotFound) {
                    matchesAll = NO;
                    break;
                }
            }
            if (matchesAll) {
                [matches addObject:station];
            }
        }
        self.results = matches;
    }
    [self.tableView reloadData];
    [self.tableView setContentOffset:CGPointMake(0.0, 0.0) animated:NO];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar
{
    [searchBar resignFirstResponder];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return MAX(1, self.results.count);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (!self.results.count) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"NoStations"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"NoStations"];
            cell.textLabel.text = @"No matching stations";
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }
        return cell;
    }
    RMStationListCell *cell = (RMStationListCell *)[tableView dequeueReusableCellWithIdentifier:@"Station"];
    if (!cell) {
        cell = [[RMStationListCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"Station"];
    }
    [cell displayStation:[self.results objectAtIndex:indexPath.row] showBorough:YES];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (self.results.count && self.navigationController.topViewController == self) {
        RMSubwayStation *station = [self.results objectAtIndex:indexPath.row];
        [self.stationSearchBar resignFirstResponder];
        RMStationDetailsViewController *details = [[RMStationDetailsViewController alloc] initWithStation:station];
        [self.navigationController pushViewController:details animated:YES];
    }
}

@end
