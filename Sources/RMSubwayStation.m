#import "RMSubwayStation.h"
#import "RMRouteBulletsView.h"
#import <dispatch/dispatch.h>

@implementation RMSubwayTrip

- (instancetype)initWithRouteID:(NSString *)routeID tripID:(NSString *)tripID serviceDate:(NSString *)serviceDate
                       feedName:(NSString *)feedName feedData:(NSData *)feedData
{
    self = [super init];
    if (self) {
        _routeID = [routeID copy];
        _tripID = [tripID copy];
        _serviceDate = [serviceDate copy];
        _feedName = [feedName copy];
        _feedData = feedData;
        if ([routeID isEqualToString:@"GS"] || [routeID isEqualToString:@"FS"] || [routeID isEqualToString:@"H"]) {
            _line = @"S";
        } else if ([routeID isEqualToString:@"SI"]) {
            _line = @"SIR";
        } else {
            _line = _routeID;
        }
    }
    return self;
}

@end

@implementation RMSubwayArrival

- (instancetype)initWithTrip:(RMSubwayTrip *)trip destination:(NSString *)destination
                   direction:(NSUInteger)direction time:(NSTimeInterval)time
{
    self = [super init];
    if (self) {
        _trip = trip;
        _destination = [destination copy];
        _direction = direction;
        _time = time;
    }
    return self;
}

- (NSString *)line
{
    return self.trip.line;
}

@end

@interface RMSubwayStation ()
@property (nonatomic, copy, readwrite) NSString *complexID;
@property (nonatomic, copy, readwrite) NSArray *lines;
@property (nonatomic, copy, readwrite) NSArray *directionTitles;
@property (nonatomic, copy, readwrite) NSDictionary *platformDirections;
@property (nonatomic, copy, readwrite) NSArray *feedNames;
@property (nonatomic, copy, readwrite) NSString *borough;
@property (nonatomic, copy, readwrite) NSString *searchText;
@end

@implementation RMSubwayStation
@end

static NSDictionary *RMReadBundledDictionary(NSString *name)
{
    NSString *path = [[NSBundle mainBundle] pathForResource:name ofType:@"plist"];
    return path ? [NSDictionary dictionaryWithContentsOfFile:path] : @{};
}

static NSDictionary *RMCatalog(void)
{
    static NSDictionary *catalog;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        catalog = RMReadBundledDictionary(@"MTASubwayCatalog");
    });
    return catalog;
}

NSString *RMStationSearchText(NSString *text)
{
    static NSDictionary *aliases;
    static NSCharacterSet *separators;
    static NSRegularExpression *ordinal;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        aliases = @{@"street": @"st", @"avenue": @"av", @"ave": @"av", @"square": @"sq",
                    @"road": @"rd", @"parkway": @"pkwy", @"boulevard": @"blvd", @"bridge": @"br",
                    @"court": @"ct", @"fort": @"ft", @"mount": @"mt", @"heights": @"hts",
                    @"wtc": @"world trade center"};
        separators = [[NSCharacterSet alphanumericCharacterSet] invertedSet];
        ordinal = [NSRegularExpression regularExpressionWithPattern:@"^([0-9]+)(st|nd|rd|th)$" options:0 error:NULL];
    });
    NSMutableArray *words = [NSMutableArray array];
    for (NSString *token in [[text lowercaseString] componentsSeparatedByCharactersInSet:separators]) {
        if (token.length) {
            NSString *plain = [ordinal stringByReplacingMatchesInString:token options:0
                range:NSMakeRange(0, token.length) withTemplate:@"$1"];
            [words addObject:[aliases objectForKey:plain] ?: plain];
        }
    }
    return [words componentsJoinedByString:@" "];
}

NSArray *RMSubwayStations(void)
{
    static NSArray *stations;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *items = [NSMutableArray array];
        for (NSDictionary *record in [RMCatalog() objectForKey:@"stations"]) {
            RMSubwayStation *station = [[RMSubwayStation alloc] init];
            station.complexID = [record objectForKey:@"id"];
            station.title = [record objectForKey:@"name"];
            station.borough = [record objectForKey:@"borough"];
            station.coordinate = (CLLocationCoordinate2D){
                [[record objectForKey:@"latitude"] doubleValue], [[record objectForKey:@"longitude"] doubleValue]
            };
            station.lines = RMSubwayBaseLines([record objectForKey:@"lines"]);
            station.subtitle = [station.lines componentsJoinedByString:@" · "];
            station.directionTitles = [record objectForKey:@"directions"];
            station.platformDirections = [record objectForKey:@"platforms"];
            station.feedNames = [record objectForKey:@"feeds"];
            station.searchText = RMStationSearchText([record objectForKey:@"search"]);
            [items addObject:station];
        }
        stations = [items copy];
    });
    return stations;
}

NSString *RMSubwayStopName(NSString *stopID)
{
    static NSDictionary *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = RMReadBundledDictionary(@"MTAStopNames");
    });
    return stopID ? [names objectForKey:stopID] : nil;
}

BOOL RMSubwayStationContainsStop(RMSubwayStation *station, NSString *stopID)
{
    NSString *complex = [[RMCatalog() objectForKey:@"complexForStop"] objectForKey:stopID];
    return [station.complexID isEqualToString:complex];
}

NSArray *RMSubwayTripPatterns(NSString *routeID)
{
    static NSDictionary *patterns;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        patterns = RMReadBundledDictionary(@"MTASubwayPatterns");
    });
    return [patterns objectForKey:routeID];
}

NSArray *RMSubwayTransferLines(NSString *stopID, NSString *line, BOOL streetTransfer)
{
    static NSDictionary *byComplex;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableDictionary *lookup = [NSMutableDictionary dictionary];
        for (NSDictionary *station in [RMCatalog() objectForKey:@"stations"]) {
            [lookup setObject:RMSubwayBaseLines([station objectForKey:@"lines"]) forKey:[station objectForKey:@"id"]];
        }
        byComplex = [lookup copy];
    });
    NSString *complexID = [[RMCatalog() objectForKey:@"complexForStop"] objectForKey:stopID];
    if (!complexID) {
        return @[];
    }
    NSArray *local = [byComplex objectForKey:complexID] ?: @[];
    NSMutableSet *lines = [NSMutableSet set];
    if (streetTransfer) {
        for (NSString *target in [[RMCatalog() objectForKey:@"linkedComplexes"] objectForKey:complexID]) {
            NSArray *connections = [byComplex objectForKey:target];
            if (connections) {
                [lines addObjectsFromArray:connections];
            }
        }
        [lines minusSet:[NSSet setWithArray:local]];
    } else {
        [lines addObjectsFromArray:local];
    }
    if (line.length) {
        [lines removeObject:RMSubwayBaseLine(line)];
    }
    return [[lines allObjects] sortedArrayUsingSelector:@selector(compare:)];
}
