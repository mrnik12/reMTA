#import "RMSubwayAlerts.h"
#import "RMBusRoutes.h"
#import "RMRouteBulletsView.h"
#import "RMSubwayStation.h"
#import "RMTransitMap.h"
#import <dispatch/dispatch.h>

static const NSTimeInterval RMAlertRefreshInterval = 60.0;
static const NSTimeInterval RMAlertMaximumFeedAge = 900.0;

@interface RMSubwayAlert ()
@property (nonatomic, copy, readwrite) NSString *category;
@property (nonatomic, copy, readwrite) NSString *headline;
@property (nonatomic, copy, readwrite) NSString *details;
@property (nonatomic, copy, readwrite) NSString *schedule;
@property (nonatomic, readwrite) NSTimeInterval postedAt;
@property (nonatomic, readwrite) NSTimeInterval updatedAt;
@property (nonatomic) NSTimeInterval advanceNotice;
@property (nonatomic) BOOL changesBoardingOrRoute;
@property (nonatomic, copy) NSArray *periods;
@property (nonatomic, copy) NSArray *selectors;
@end

@implementation RMSubwayAlert
@end

static NSString *RMAlertString(id value)
{
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

static NSArray *RMAlertArray(id value)
{
    return [value isKindOfClass:[NSArray class]] ? value : @[];
}

static NSDictionary *RMAlertDictionary(id value)
{
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

static NSTimeInterval RMAlertTime(id value)
{
    return [value respondsToSelector:@selector(doubleValue)] ? [value doubleValue] : 0.0;
}

static NSTimeInterval RMAlertServerTime(NSHTTPURLResponse *response)
{
    NSDictionary *headers = [response allHeaderFields];
    for (NSString *header in headers) {
        if ([header caseInsensitiveCompare:@"Date"] == NSOrderedSame) {
            NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
            formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
            formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
            formatter.dateFormat = @"EEE, dd MMM yyyy HH:mm:ss 'GMT'";
            NSDate *date = [formatter dateFromString:RMAlertString([headers objectForKey:header]) ?: @""];
            if (date) {
                return [date timeIntervalSince1970];
            }
            break;
        }
    }
    return [[NSDate date] timeIntervalSince1970];
}

static NSString *RMAlertEnglishText(id value)
{
    for (id item in RMAlertArray([RMAlertDictionary(value) objectForKey:@"translation"])) {
        NSDictionary *translation = RMAlertDictionary(item);
        if ([[translation objectForKey:@"language"] isEqual:@"en"]) {
            return [RMAlertString([translation objectForKey:@"text"])
                stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        }
    }
    return nil;
}

static BOOL RMAlertChangesBoardingOrRoute(NSString *category)
{
    NSString *text = [category lowercaseString];
    if (!text.length) {
        return NO;
    }
    for (NSString *term in @[@"rerout", @"detour", @"skip", @"boarding change", @"express to local",
                             @"local to express", @"suspend", @"extra transfer"]) {
        if ([text rangeOfString:term].location != NSNotFound) {
            return YES;
        }
    }
    return NO;
}

static NSArray *RMDecodeAlerts(NSArray *entities, BOOL combined, BOOL bus)
{
    NSMutableArray *alerts = [NSMutableArray array];
    for (id item in entities) {
        NSDictionary *entity = RMAlertDictionary(item);
        NSDictionary *value = RMAlertDictionary([entity objectForKey:@"alert"]);
        NSArray *selectors = RMAlertArray([value objectForKey:@"informed_entity"]);
        if (combined) {
            BOOL hasMatchingAgency = NO;
            for (id item in selectors) {
                NSString *agency = [RMAlertDictionary(item) objectForKey:@"agency_id"];
                BOOL matches = bus ? ([agency isEqual:@"MTA NYCT"] || [agency isEqual:@"MTABC"])
                                   : [agency isEqual:@"MTASBWY"];
                if (matches) {
                    hasMatchingAgency = YES;
                    break;
                }
            }
            if (!hasMatchingAgency) {
                continue;
            }
        }
        NSString *headline = RMAlertEnglishText([value objectForKey:@"header_text"]);
        if (!headline.length) {
            continue;
        }
        NSDictionary *metadata = RMAlertDictionary([value objectForKey:@"transit_realtime.mercury_alert"]);
        RMSubwayAlert *alert = [[RMSubwayAlert alloc] init];
        alert.category = RMAlertString([metadata objectForKey:@"alert_type"]);
        alert.changesBoardingOrRoute = RMAlertChangesBoardingOrRoute(alert.category);
        alert.headline = headline;
        alert.details = RMAlertEnglishText([value objectForKey:@"description_text"]);
        alert.schedule = RMAlertEnglishText([metadata objectForKey:@"human_readable_active_period"]);
        alert.postedAt = RMAlertTime([metadata objectForKey:@"created_at"]);
        alert.updatedAt = RMAlertTime([metadata objectForKey:@"updated_at"]);
        alert.advanceNotice = MAX(0.0, RMAlertTime([metadata objectForKey:@"display_before_active"]));
        alert.periods = RMAlertArray([value objectForKey:@"active_period"]);
        alert.selectors = selectors;
        [alerts addObject:alert];
    }
    return alerts;
}

static BOOL RMAlertIsVisible(RMSubwayAlert *alert, NSTimeInterval now, BOOL includeAdvance)
{
    if (!alert.periods.count) {
        return YES;
    }
    for (id item in alert.periods) {
        NSDictionary *period = RMAlertDictionary(item);
        if (!period) {
            continue;
        }
        NSTimeInterval start = RMAlertTime([period objectForKey:@"start"]);
        NSTimeInterval end = RMAlertTime([period objectForKey:@"end"]);
        NSTimeInterval displayStart = start - (includeAdvance ? alert.advanceNotice : 0.0);
        if (displayStart <= now && (!end || now < end)) {
            return YES;
        }
    }
    return NO;
}

static NSUInteger RMAlertDisplayOrder(RMSubwayAlert *alert, NSTimeInterval now)
{
    NSUInteger active = RMAlertIsVisible(alert, now, NO) ? 0 : 2;
    return active + (alert.changesBoardingOrRoute ? 0 : 1);
}

static NSString *RMAlertStationLine(NSString *route, RMSubwayStation *station)
{
    if (!route.length) {
        return nil;
    }
    if ([route isEqualToString:@"GS"] || [route isEqualToString:@"FS"] || [route isEqualToString:@"H"]) {
        // These shuttles share an S bullet but serve different stations.
        BOOL servesStation = NO;
        for (NSDictionary *pattern in RMSubwayTripPatterns(route)) {
            for (NSString *stop in [pattern objectForKey:@"stops"]) {
                if ([station.platformDirections objectForKey:stop]) {
                    servesStation = YES;
                    break;
                }
            }
            if (servesStation) {
                break;
            }
        }
        return servesStation ? @"S" : nil;
    }
    if ([route isEqualToString:@"SI"]) {
        return @"SIR";
    }
    if ([station.lines containsObject:route]) {
        return route;
    }
    if ([route isEqualToString:@"6X"] || [route isEqualToString:@"7X"] || [route isEqualToString:@"FX"]) {
        // An express-only alert should not appear at a local-only stop.
        for (NSDictionary *pattern in RMSubwayTripPatterns(route)) {
            for (NSString *stop in [pattern objectForKey:@"stops"]) {
                if ([station.platformDirections objectForKey:stop]) {
                    return [route substringToIndex:1];
                }
            }
        }
    }
    return nil;
}

static BOOL RMAlertRouteServesStop(NSString *route, NSString *stop)
{
    for (NSDictionary *pattern in RMSubwayTripPatterns(route)) {
        for (NSString *platform in [pattern objectForKey:@"stops"]) {
            if ([platform isEqualToString:stop] ||
                (platform.length == stop.length + 1 && [platform hasPrefix:stop])) {
                return YES;
            }
        }
    }
    return NO;
}

static void RMAddAlertRoutes(NSMutableSet *matches, NSDictionary *selector, NSSet *routeIDs)
{
    NSString *route = RMAlertString([selector objectForKey:@"route_id"]);
    NSString *stop = RMAlertString([selector objectForKey:@"stop_id"]);
    if ([route isEqualToString:@"SIR"]) {
        route = @"SI";
    }
    if (route.length && ![route isEqualToString:@"S"]) {
        NSString *base = RMSubwayBaseLine(route);
        if ([routeIDs containsObject:base]) {
            [matches addObject:base];
        }
        return;
    }
    // A stop-only notice applies to services at that stop. The generic S is shared by the three shuttles.
    NSArray *candidates = route.length ? @[@"GS", @"FS", @"H"] : [routeIDs allObjects];
    for (NSString *candidate in candidates) {
        NSString *express = [candidate stringByAppendingString:@"X"];
        BOOL hasExpress = ![RMSubwayBaseLine(express) isEqualToString:express];
        if (!stop.length || RMAlertRouteServesStop(candidate, stop) ||
            (hasExpress && RMAlertRouteServesStop(express, stop))) {
            [matches addObject:candidate];
        }
    }
}

static NSDictionary *RMIndexAlerts(NSArray *alerts, RMSubwayStation *station, BOOL bus, NSTimeInterval now)
{
    if (!alerts) {
        return nil;
    }
    NSMutableDictionary *byLine = [NSMutableDictionary dictionary];
    NSArray *routes = bus ? RMBusRoutes() : station ? nil : RMTransitLines();
    NSSet *routeIDs = routes ? [NSSet setWithArray:[routes valueForKey:@"routeID"]] : nil;
    for (RMSubwayAlert *alert in alerts) {
        if (!RMAlertIsVisible(alert, now, YES)) {
            continue;
        }
        NSMutableSet *matchedLines = [NSMutableSet set];
        for (id item in alert.selectors) {
            NSDictionary *selector = RMAlertDictionary(item);
            if (bus) {
                NSString *agency = RMAlertString([selector objectForKey:@"agency_id"]);
                NSString *route = RMAlertString([selector objectForKey:@"route_id"]);
                if (agency.length && route.length) {
                    NSString *routeID = [routeIDs containsObject:route] ? route :
                        [NSString stringWithFormat:@"%@_%@", agency, route];
                    if ([routeIDs containsObject:routeID]) {
                        [matchedLines addObject:routeID];
                    }
                }
                continue;
            }
            if (![[selector objectForKey:@"agency_id"] isEqual:@"MTASBWY"]) {
                continue;
            }
            if (!station) {
                RMAddAlertRoutes(matchedLines, selector, routeIDs);
                continue;
            }
            NSString *stop = RMAlertString([selector objectForKey:@"stop_id"]);
            if (stop.length && !RMSubwayStationContainsStop(station, stop)) {
                continue;
            }
            NSString *route = RMAlertString([selector objectForKey:@"route_id"]);
            if (!route.length && stop.length) {
                [matchedLines addObjectsFromArray:station.lines];
            } else {
                NSString *line = RMAlertStationLine(route, station);
                if (line && [station.lines containsObject:line]) {
                    [matchedLines addObject:line];
                }
            }
        }
        for (NSString *line in matchedLines) {
            NSMutableArray *lineAlerts = [byLine objectForKey:line];
            if (!lineAlerts) {
                lineAlerts = [NSMutableArray array];
                [byLine setObject:lineAlerts forKey:line];
            }
            [lineAlerts addObject:alert];
        }
    }
    for (NSMutableArray *lineAlerts in [byLine allValues]) {
        [lineAlerts sortUsingComparator:^NSComparisonResult(RMSubwayAlert *first, RMSubwayAlert *second) {
            NSUInteger firstOrder = RMAlertDisplayOrder(first, now);
            NSUInteger secondOrder = RMAlertDisplayOrder(second, now);
            if (firstOrder != secondOrder) {
                return firstOrder < secondOrder ? NSOrderedAscending : NSOrderedDescending;
            }
            if (first.postedAt != second.postedAt) {
                return first.postedAt > second.postedAt ? NSOrderedAscending : NSOrderedDescending;
            }
            return [first.headline compare:second.headline];
        }];
    }
    return byLine;
}

@interface RMAlertFeedCache : NSObject
@property (nonatomic, copy) NSArray *snapshot;
@property (nonatomic) NSTimeInterval refreshAt;
@property (nonatomic) NSTimeInterval expiresAt;
@property (nonatomic) NSTimeInterval snapshotTimestamp;
@property (nonatomic) NSTimeInterval snapshotReceivedAt;
@property (nonatomic) NSTimeInterval snapshotServerTime;
@property (nonatomic, strong) NSMutableArray *waiting;
@end

@implementation RMAlertFeedCache
@end

static void RMFetchAlertFeed(NSString *feedName, BOOL bus, void (^completion)(NSArray *, NSTimeInterval, NSTimeInterval))
{
    NSURL *url = [NSURL URLWithString:[@"https://api-endpoint.mta.info/Dataservice/mtagtfsfeeds/camsys%2F"
        stringByAppendingString:feedName]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:12.0];
    if (bus) {
        // Request plain JSON from the gateway for the legacy iOS networking stack.
        [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    }
    NSOperationQueue *queue = [[NSOperationQueue alloc] init];
    [NSURLConnection sendAsynchronousRequest:request queue:queue completionHandler:
     ^(NSURLResponse *response, NSData *data, NSError *error) {
        BOOL valid = !error && data.length && data.length <= 2 * 1024 * 1024 &&
            [response isKindOfClass:[NSHTTPURLResponse class]] && [(NSHTTPURLResponse *)response statusCode] == 200 &&
            [response.URL.scheme isEqualToString:@"https"] && [response.URL.host isEqualToString:url.host];
        NSDictionary *feed = valid ? RMAlertDictionary([NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]) : nil;
        NSTimeInterval serverTime = valid ? RMAlertServerTime((NSHTTPURLResponse *)response) : 0.0;
        NSTimeInterval timestamp = RMAlertTime([RMAlertDictionary([feed objectForKey:@"header"]) objectForKey:@"timestamp"]);
        NSTimeInterval age = serverTime - timestamp;
        id entities = [feed objectForKey:@"entity"];
        NSArray *alerts = nil;
        BOOL combined = [feedName isEqualToString:@"all-alerts.json"];
        if (timestamp > 0.0 && age < RMAlertMaximumFeedAge && age >= -60.0 &&
            [entities isKindOfClass:[NSArray class]]) {
            alerts = RMDecodeAlerts(entities, combined, bus);
        }
        if (!alerts && !combined) {
            RMFetchAlertFeed(@"all-alerts.json", bus, completion);
        } else {
            completion(alerts, timestamp, serverTime);
        }
    }];
}

@implementation RMSubwayAlerts

+ (void)loadForStation:(RMSubwayStation *)station completion:(void (^)(NSDictionary *))completion
{
    [self loadBusFeed:NO completion:^(NSArray *alerts, NSTimeInterval now) {
        completion(RMIndexAlerts(alerts, station, NO, now));
    }];
}

+ (void)loadByRouteWithCompletion:(void (^)(NSDictionary *))completion
{
    [self loadBusFeed:NO completion:^(NSArray *alerts, NSTimeInterval now) {
        completion(RMIndexAlerts(alerts, nil, NO, now));
    }];
}

+ (void)loadBusByRouteWithCompletion:(void (^)(NSDictionary *))completion
{
    [self loadBusFeed:YES completion:^(NSArray *alerts, NSTimeInterval now) {
        completion(RMIndexAlerts(alerts, nil, YES, now));
    }];
}

+ (void)loadBusFeed:(BOOL)bus completion:(void (^)(NSArray *, NSTimeInterval))completion
{
    // Each mode shares its own request and snapshot across list and detail views.
    static RMAlertFeedCache *subwayCache;
    static RMAlertFeedCache *busCache;
    if (!subwayCache) {
        subwayCache = [[RMAlertFeedCache alloc] init];
        busCache = [[RMAlertFeedCache alloc] init];
    }
    RMAlertFeedCache *state = bus ? busCache : subwayCache;
    __weak RMAlertFeedCache *weakState = state;
    void (^deliver)(NSArray *) = ^(NSArray *alerts) {
        RMAlertFeedCache *current = weakState;
        NSTimeInterval elapsed = [[NSProcessInfo processInfo] systemUptime] - current.snapshotReceivedAt;
        NSTimeInterval now = current.snapshotServerTime + elapsed;
        completion(alerts, now);
    };
    NSTimeInterval now = [[NSProcessInfo processInfo] systemUptime];
    if (now < state.refreshAt) {
        deliver(now < state.expiresAt ? state.snapshot : nil);
        return;
    }
    if (state.waiting) {
        [state.waiting addObject:[deliver copy]];
        return;
    }
    state.waiting = [NSMutableArray arrayWithObject:[deliver copy]];
    NSString *feedName = bus ? @"bus-alerts.json" : @"subway-alerts.json";
    RMFetchAlertFeed(feedName, bus, ^(NSArray *alerts, NSTimeInterval timestamp, NSTimeInterval serverTime) {
        NSTimeInterval receivedAt = [[NSProcessInfo processInfo] systemUptime];
        NSTimeInterval age = serverTime - timestamp;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (alerts && timestamp > state.snapshotTimestamp) {
                state.snapshot = alerts;
                state.snapshotTimestamp = timestamp;
                state.snapshotReceivedAt = receivedAt;
                state.snapshotServerTime = serverTime;
                state.expiresAt = receivedAt + RMAlertMaximumFeedAge - MAX(0.0, age);
            }
            state.refreshAt = receivedAt + (alerts ? RMAlertRefreshInterval : 15.0);
            NSArray *callbacks = state.waiting;
            state.waiting = nil;
            for (void (^callback)(NSArray *) in callbacks) {
                callback(receivedAt < state.expiresAt ? state.snapshot : nil);
            }
        });
    });
}

@end
