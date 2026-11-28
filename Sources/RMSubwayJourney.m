#import "RMSubwayJourney.h"
#import "RMGTFSRealtime.h"
#import "RMSubwayStation.h"
#include <string.h>

@interface RMSubwayJourneyStop ()
@property (nonatomic, copy, readwrite) NSString *stopID;
@property (nonatomic, readwrite) NSTimeInterval arrival;
@property (nonatomic, readwrite) NSTimeInterval departure;
@property (nonatomic, readwrite, getter=isSkipped) BOOL skipped;
@property (nonatomic, readwrite) BOOL arrivalCertain;
@property (nonatomic, readwrite) BOOL departureCertain;
@end

@implementation RMSubwayJourneyStop
@end

@interface RMSubwayJourney ()
@property (nonatomic, copy, readwrite) NSArray *stops;
@property (nonatomic, copy, readwrite) NSArray *itinerary;
@property (nonatomic, readwrite) BOOL completeItinerary;
@property (nonatomic, readwrite) NSTimeInterval timestamp;
@property (nonatomic, copy, readwrite) NSString *positionStop;
@property (nonatomic, readwrite) RMSubwayTrainPosition positionStatus;
@property (nonatomic, readwrite) NSTimeInterval positionTimestamp;
@end

static NSString *RMStopString(RMGTFSBytes bytes)
{
    return bytes.length && bytes.length <= 32
        ? [[NSString alloc] initWithBytes:bytes.bytes length:bytes.length encoding:NSUTF8StringEncoding] : nil;
}

static void RMCollectJourneyStop(const RMGTFSStop *event, void *context)
{
    NSString *stopID = RMStopString(event->stopID);
    if (stopID) {
        RMSubwayJourneyStop *stop = [[RMSubwayJourneyStop alloc] init];
        stop.stopID = stopID;
        stop.skipped = event->relationship == 1;
        if (event->relationship != 2) {
            stop.arrival = event->arrivalTime;
            stop.departure = event->departureTime;
            stop.arrivalCertain = event->arrivalCertain;
            stop.departureCertain = event->departureCertain;
        }
        [(__bridge NSMutableArray *)context addObject:stop];
    }
}

static BOOL RMPathContainsStops(NSArray *path, NSArray *reported)
{
    if (![[path lastObject] isEqual:[reported lastObject]]) {
        return NO;
    }
    NSUInteger index = 0;
    for (NSString *stopID in path) {
        if (index < reported.count && [stopID isEqual:[reported objectAtIndex:index]]) {
            index++;
        }
    }
    return index == reported.count;
}

@implementation RMSubwayJourney

+ (instancetype)journeyForTrip:(RMSubwayTrip *)trip data:(NSData *)data
{
    if (!data.length || data.length > 2 * 1024 * 1024 || !trip.tripID.length) {
        return nil;
    }
    const char *identity = [trip.tripID UTF8String];
    const char *date = [trip.serviceDate UTF8String];
    RMGTFSBytes bytes = {data.bytes, data.length};
    RMGTFSBytes tripID = {(const uint8_t *)identity, strlen(identity)};
    RMGTFSBytes serviceDate = {(const uint8_t *)date, date ? strlen(date) : 0};
    NSMutableArray *stops = [NSMutableArray array];
    RMGTFSJourney result;
    if (!RMGTFSReadJourney(bytes, tripID, serviceDate, &result, RMCollectJourneyStop, (__bridge void *)stops) ||
        (!result.hasTrip && !result.hasPosition)) {
        return nil;
    }

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    if (result.feedTimestamp <= now - 120.0 || result.feedTimestamp > now + 60.0) {
        return nil;
    }
    RMSubwayJourney *journey = [[self alloc] init];
    journey.stops = stops;
    journey.timestamp = result.feedTimestamp;
    if (result.hasPosition && result.positionTimestamp > now - 120.0 && result.positionTimestamp <= now + 60.0) {
        journey.positionStop = RMStopString(result.positionStop);
        journey.positionTimestamp = result.positionTimestamp;
        journey.positionStatus = (RMSubwayTrainPosition)result.positionStatus;
    }

    NSArray *reported = [stops valueForKey:@"stopID"];
    NSString *shape = [[trip.tripID componentsSeparatedByString:@"_"] lastObject];
    NSMutableArray *matches = [NSMutableArray array];
    for (NSDictionary *pattern in RMSubwayTripPatterns(trip.routeID)) {
        NSArray *path = [pattern objectForKey:@"stops"];
        if (reported.count && RMPathContainsStops(path, reported) &&
            (!journey.positionStop || [path containsObject:journey.positionStop])) {
            if ([[pattern objectForKey:@"shape"] isEqual:shape]) {
                [matches setArray:@[path]];
                break;
            }
            if (![matches containsObject:path]) {
                [matches addObject:path];
            }
        }
    }
    journey.completeItinerary = matches.count == 1;
    journey.itinerary = journey.completeItinerary ? [matches objectAtIndex:0] : reported;
    if (!journey.itinerary.count && journey.positionStop) {
        journey.itinerary = @[journey.positionStop];
    }
    return journey;
}

@end
