#import "RMLiveSubwayFeed.h"
#import "RMGTFSRealtime.h"
#import "RMSubwayJourney.h"
#import "RMSubwayStation.h"
#import <dispatch/dispatch.h>
#include <string.h>

const NSTimeInterval RMLiveArrivalGrace = 20.0;
static const NSTimeInterval RMMaximumFeedAge = 120.0;

@interface RMLiveSubwayFeed ()
@property (nonatomic, readwrite) NSTimeInterval timestamp;
@property (nonatomic, readwrite) NSTimeInterval expiresAt;
@property (nonatomic, copy, readwrite) NSArray *arrivals;
@end

static NSString *RMStringFromFeed(RMGTFSBytes bytes)
{
    if (!bytes.length || bytes.length > 256) {
        return nil;
    }
    return [[NSString alloc] initWithBytes:bytes.bytes length:bytes.length encoding:NSUTF8StringEncoding];
}

static void RMCollectArrival(const RMGTFSArrival *prediction, void *opaqueContext)
{
    NSDictionary *context = (__bridge NSDictionary *)opaqueContext;
    NSTimeInterval now = [[context objectForKey:@"now"] doubleValue];
    NSTimeInterval time = prediction->time;
    if (time < now - RMLiveArrivalGrace || time > now + 3600.0) {
        return;
    }
    RMSubwayStation *station = [context objectForKey:@"station"];
    NSString *routeID = RMStringFromFeed(prediction->routeID);
    if (!routeID || !RMSubwayTripPatterns(routeID).count) {
        return;
    }

    NSString *tripID = RMStringFromFeed(prediction->tripID);
    if (!tripID.length) {
        return;
    }
    NSMutableDictionary *arrivals = [context objectForKey:@"arrivals"];
    NSString *date = RMStringFromFeed(prediction->serviceDate);
    NSString *key = [NSString stringWithFormat:@"%@/%@", date ?: @"", tripID];
    RMSubwayArrival *previous = [arrivals objectForKey:key];
    if (previous && previous.time <= time) {
        return;
    }

    NSString *platform = [[context objectForKey:@"platforms"] objectAtIndex:prediction->platformIndex];
    NSString *terminal = RMStringFromFeed(prediction->terminalStop);
    NSString *destination = @"Destination unavailable";
    if ([terminal isEqualToString:platform]) {
        destination = @"Terminates here";
    } else if (terminal) {
        NSString *stopName = RMSubwayStopName(terminal);
        if (stopName) {
            destination = stopName;
        }
    }
    NSUInteger direction = [[station.platformDirections objectForKey:platform] unsignedIntegerValue];
    RMSubwayTrip *trip = [[RMSubwayTrip alloc] initWithRouteID:routeID tripID:tripID serviceDate:date
        feedName:[context objectForKey:@"feed"] feedData:[context objectForKey:@"data"]];
    RMSubwayArrival *arrival = [[RMSubwayArrival alloc] initWithTrip:trip destination:destination
                                                         direction:direction time:time];
    [arrivals setObject:arrival forKey:key];
}

@implementation RMLiveSubwayFeed

+ (RMLiveSubwayFeed *)decodeData:(NSData *)data station:(RMSubwayStation *)station feedName:(NSString *)name
{
    if (!data.length || data.length > 2 * 1024 * 1024) {
        return nil;
    }
    NSArray *platforms = [station.platformDirections allKeys];
    RMGTFSBytes platformBytes[16];
    if (platforms.count > sizeof(platformBytes) / sizeof(platformBytes[0])) {
        return nil;
    }
    for (NSUInteger index = 0; index < platforms.count; index++) {
        const char *platform = [[platforms objectAtIndex:index] UTF8String];
        platformBytes[index] = (RMGTFSBytes){(const uint8_t *)platform, strlen(platform)};
    }

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSMutableDictionary *arrivals = [NSMutableDictionary dictionary];
    NSDictionary *context = @{@"now": @(now), @"station": station, @"platforms": platforms,
                              @"feed": name, @"data": data, @"arrivals": arrivals};
    RMGTFSBytes bytes = {data.bytes, data.length};
    uint64_t timestamp = 0;
    if (!RMGTFSReadFeed(bytes, platformBytes, platforms.count, &timestamp, RMCollectArrival,
                        (__bridge void *)context) ||
        timestamp + RMMaximumFeedAge <= now || timestamp > now + 60.0) {
        return nil;
    }
    RMLiveSubwayFeed *feed = [[self alloc] init];
    feed.timestamp = timestamp;
    feed.expiresAt = timestamp + RMMaximumFeedAge;
    feed.arrivals = [arrivals allValues];
    return feed;
}

+ (NSOperationQueue *)workQueue
{
    static NSOperationQueue *queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = [[NSOperationQueue alloc] init];
        queue.maxConcurrentOperationCount = 2;
    });
    return queue;
}

+ (void)requestDataForFeed:(NSString *)name completion:(void (^)(NSData *data))completion
{
    NSString *address = [@"https://api-endpoint.mta.info/Dataservice/mtagtfsfeeds/nyct%2F" stringByAppendingString:name];
    NSURLRequest *request = [NSURLRequest requestWithURL:[NSURL URLWithString:address]
                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:12.0];
    [NSURLConnection sendAsynchronousRequest:request queue:[self workQueue] completionHandler:
     ^(NSURLResponse *response, NSData *data, NSError *error) {
        BOOL valid = !error && [response isKindOfClass:[NSHTTPURLResponse class]] &&
            [(NSHTTPURLResponse *)response statusCode] == 200 &&
            [response.URL.scheme isEqualToString:@"https"] &&
            [response.URL.host isEqualToString:@"api-endpoint.mta.info"];
        completion(valid ? data : nil);
    }];
}

+ (void)loadFeedNamed:(NSString *)name station:(RMSubwayStation *)station
           completion:(void (^)(RMLiveSubwayFeed *feed))completion
{
    [self requestDataForFeed:name completion:^(NSData *data) {
        RMLiveSubwayFeed *feed = [self decodeData:data station:station feedName:name];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(feed);
        });
    }];
}

+ (void)loadJourneyForTrip:(RMSubwayTrip *)trip useSnapshot:(BOOL)useSnapshot
                 completion:(void (^)(RMSubwayJourney *journey))completion
{
    void (^decode)(NSData *) = ^(NSData *data) {
        RMSubwayJourney *journey = [RMSubwayJourney journeyForTrip:trip data:data];
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(journey);
        });
    };
    if (useSnapshot && trip.feedData) {
        [[self workQueue] addOperationWithBlock:^{
            decode(trip.feedData);
        }];
    } else {
        [self requestDataForFeed:trip.feedName completion:decode];
    }
}

@end
