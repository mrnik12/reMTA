#import "RMMoreViewController.h"

@interface RMAboutViewController : RMTableViewController
@end

@implementation RMAboutViewController

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return 1;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.text = @"reMTA";
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    return @"reMTA is an independent app and is not affiliated with the MTA.";
}

@end

// The legacy toolchain lacks Clang's availability runtime. The OS check guards these calls.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunguarded-availability"
static NSString *RMMapSizeText(long long bytes)
{
    if (RMUsesIOS6UIKit()) {
        return [NSByteCountFormatter stringFromByteCount:bytes countStyle:NSByteCountFormatterCountStyleFile];
    }
    if (bytes >= 1000000) {
        return [NSString localizedStringWithFormat:@"%.1f MB", bytes / 1000000.0];
    }
    if (bytes >= 1000) {
        return [NSString localizedStringWithFormat:@"%.0f KB", bytes / 1000.0];
    }
    return [NSString localizedStringWithFormat:@"%lld B", bytes];
}

#pragma clang diagnostic pop

static NSArray *RMOfficialMaps(BOOL busMaps)
{
    return busMaps ? @[
            @[@"Brooklyn", @"5261"], @[@"Bronx", @"5366"], @[@"Manhattan", @"5391"],
            @[@"Queens Express", @"40256"], @[@"Queens Local", @"5371"],
            @[@"Staten Island", @"5376"], @[@"Staten Island Express", @"5381"]
        ] : @[
            @[@"Subway Map", @"5256"], @[@"Late Night Map", @"5336"],
            @[@"Geographic Accessible Stations", @"5346"]
        ];
}

static NSString *RMOfflineMapPath(NSString *mapID)
{
    NSString *support = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) objectAtIndex:0];
    NSString *filename = [mapID isEqualToString:@"5371"] ? @"QueensLocal.pdf" : [mapID stringByAppendingPathExtension:@"pdf"];
    return [[support stringByAppendingPathComponent:@"OfflineMaps"] stringByAppendingPathComponent:filename];
}

static NSMutableSet *RMOfflineMapDownloads(void)
{
    static NSMutableSet *downloads;
    if (!downloads) {
        downloads = [[NSMutableSet alloc] init];
    }
    return downloads;
}

static NSString * const RMOfflineMapsChanged = @"RMOfflineMapsChanged";

@interface RMOfficialMapViewController : RMViewController <UIActionSheetDelegate>
- (instancetype)initWithBusMaps:(BOOL)busMaps;
@end

@implementation RMOfficialMapViewController {
    NSArray *_maps;
    NSUInteger _selectedMap;
    UIActivityIndicatorView *_downloadIndicator;
    UIWebView *_messageView;
}

- (instancetype)initWithBusMaps:(BOOL)busMaps
{
    self = [super init];
    if (self) {
        self.title = busMaps ? @"Bus Map" : @"Subway Map";
        _maps = RMOfficialMaps(busMaps);
    }
    return self;
}

- (void)loadView
{
    self.view = [[UIView alloc] initWithFrame:[[UIScreen mainScreen] applicationFrame]];
    _messageView = [[UIWebView alloc] initWithFrame:self.view.bounds];
    _messageView.scalesPageToFit = YES;
    _messageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_messageView];
    _downloadIndicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
    _downloadIndicator.center = CGPointMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds));
    _downloadIndicator.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                                          UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    [self.view addSubview:_downloadIndicator];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Maps"
        style:UIBarButtonItemStyleBordered target:self action:@selector(chooseMap:)];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(mapDownloadFinished:)
        name:RMOfflineMapsChanged object:nil];
    [self displaySelectedMap];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidUnload
{
    [super viewDidUnload];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:RMOfflineMapsChanged object:nil];
    [_messageView stopLoading];
    _messageView = nil;
    _downloadIndicator = nil;
}

- (void)displaySelectedMap
{
    NSArray *map = [_maps objectAtIndex:_selectedMap];
    self.title = [map objectAtIndex:0];
    NSString *mapID = [map objectAtIndex:1];
    NSString *path = RMOfflineMapPath(mapID);
    [_downloadIndicator stopAnimating];
    if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
        [_messageView loadRequest:[NSURLRequest requestWithURL:[NSURL fileURLWithPath:path]]];
        return;
    }
    [_messageView loadHTMLString:@"<meta name='viewport' content='width=device-width'><p><strong>Downloading map...</strong></p><p>It will be available offline after this download.</p>" baseURL:nil];
    
    [_downloadIndicator startAnimating];
    if ([RMOfflineMapDownloads() containsObject:mapID]) {
        return;
    }
    [RMOfflineMapDownloads() addObject:mapID];
    NSString *directory = [path stringByDeletingLastPathComponent];
    NSURL *url = [NSURL URLWithString:[@"https://www.mta.info/map/" stringByAppendingString:mapID]];
    NSURLRequest *request = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:60.0];
    [NSURLConnection sendAsynchronousRequest:request queue:[[NSOperationQueue alloc] init]
        completionHandler:^(NSURLResponse *response, NSData *data, NSError *error) {
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        CGPDFDocumentRef pdf = NULL;
        if (!error && [http isKindOfClass:[NSHTTPURLResponse class]] && http.statusCode == 200 &&
            [response.URL.scheme isEqualToString:@"https"] && data.length) {
            CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
            if (provider) {
                pdf = CGPDFDocumentCreateWithProvider(provider);
                CGDataProviderRelease(provider);
            }
        }
        BOOL saved = pdf && CGPDFDocumentGetNumberOfPages(pdf) > 0 &&
            [[NSFileManager defaultManager] createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil] &&
            [data writeToFile:path atomically:YES];
        if (pdf) {
            CGPDFDocumentRelease(pdf);
        }
        if (saved) {
            [[NSURL fileURLWithPath:path] setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [RMOfflineMapDownloads() removeObject:mapID];
            [[NSNotificationCenter defaultCenter] postNotificationName:RMOfflineMapsChanged object:mapID
                userInfo:@{@"saved": @(saved)}];
        });
    }];
}

- (void)mapDownloadFinished:(NSNotification *)notification
{
    if (![[[_maps objectAtIndex:_selectedMap] objectAtIndex:1] isEqualToString:notification.object]) {
        return;
    }
    if ([[notification.userInfo objectForKey:@"saved"] boolValue]) {
        [self displaySelectedMap];
    } else {
        [_downloadIndicator stopAnimating];
        [_messageView loadHTMLString:@"<meta name='viewport' content='width=device-width'><p>Could not download this map.</p><p>Check your connection and select the map again to retry.</p>" baseURL:nil];
    }
}

- (void)chooseMap:(UIBarButtonItem *)sender
{
    UIActionSheet *options = [[UIActionSheet alloc] initWithTitle:@"Official MTA Maps" delegate:self
        cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    for (NSArray *map in _maps) {
        [options addButtonWithTitle:[map objectAtIndex:0]];
    }
    options.cancelButtonIndex = [options addButtonWithTitle:@"Cancel"];
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
        [options showFromBarButtonItem:sender animated:YES];
    } else {
        [options showFromTabBar:self.tabBarController.tabBar];
    }
}

- (void)actionSheet:(UIActionSheet *)actionSheet clickedButtonAtIndex:(NSInteger)buttonIndex
{
    if ((NSUInteger)buttonIndex < _maps.count) {
        _selectedMap = (NSUInteger)buttonIndex;
        [self displaySelectedMap];
    }
}

@end

@interface RMMapStorageController : RMTableViewController
@end

@implementation RMMapStorageController {
    NSArray *_downloadedMaps;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(mapDownloadFinished:)
        name:RMOfflineMapsChanged object:nil];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidUnload
{
    [super viewDidUnload];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:RMOfflineMapsChanged object:nil];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self reloadMaps];
}

- (void)reloadMaps
{
    NSMutableArray *downloaded = [NSMutableArray array];
    for (NSArray *map in [RMOfficialMaps(NO) arrayByAddingObjectsFromArray:RMOfficialMaps(YES)]) {
        if ([[NSFileManager defaultManager] fileExistsAtPath:RMOfflineMapPath([map objectAtIndex:1])]) {
            [downloaded addObject:map];
        }
    }
    _downloadedMaps = [downloaded copy];
    self.navigationItem.rightBarButtonItem = _downloadedMaps.count ? self.editButtonItem : nil;
    if (!_downloadedMaps.count) {
        [self setEditing:NO animated:NO];
    }
    [self.tableView reloadData];
}

- (void)mapDownloadFinished:(NSNotification *)notification
{
    [self reloadMaps];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return MAX(1, _downloadedMaps.count);
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    return @"Open a map to download it again.";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (_downloadedMaps.count) {
        NSArray *map = [_downloadedMaps objectAtIndex:indexPath.row];
        NSDictionary *attributes = [[NSFileManager defaultManager] attributesOfItemAtPath:RMOfflineMapPath([map objectAtIndex:1]) error:nil];
        cell.textLabel.text = [map objectAtIndex:0];
        cell.textLabel.adjustsFontSizeToFitWidth = YES;
        cell.detailTextLabel.text = RMMapSizeText([[attributes objectForKey:NSFileSize] longLongValue]);
    } else {
        cell.textLabel.text = @"No downloaded maps";
    }
    return cell;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath
{
    return _downloadedMaps.count > 0;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style
    forRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (style != UITableViewCellEditingStyleDelete) {
        return;
    }
    NSArray *map = [_downloadedMaps objectAtIndex:indexPath.row];
    if (![[NSFileManager defaultManager] removeItemAtPath:RMOfflineMapPath([map objectAtIndex:1]) error:nil]) {
        [[[UIAlertView alloc] initWithTitle:@"Could Not Delete Map" message:@"Try again."
            delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
    }
    [self reloadMaps];
}

@end

@implementation RMMoreViewController

- (instancetype)init
{
    self = [super initWithStyle:UITableViewStyleGrouped];
    if (self) {
        self.title = @"More";
    }
    return self;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return 4;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.text = [@[@"Subway Map", @"Bus Map", @"Storage", @"About"] objectAtIndex:indexPath.row];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row < 2) {
        RMOfficialMapViewController *maps = [[RMOfficialMapViewController alloc] initWithBusMaps:indexPath.row == 1];
        [self.navigationController pushViewController:maps animated:YES];
        return;
    }
    if (indexPath.row == 2) {
        RMMapStorageController *storage = [[RMMapStorageController alloc] initWithStyle:UITableViewStyleGrouped];
        storage.title = @"Storage";
        [self.navigationController pushViewController:storage animated:YES];
        return;
    }
    RMAboutViewController *about = [[RMAboutViewController alloc] initWithStyle:UITableViewStyleGrouped];
    about.title = @"About";
    [self.navigationController pushViewController:about animated:YES];
}

@end
