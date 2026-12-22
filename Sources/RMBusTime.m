#import "RMBusTime.h"
#import <dispatch/dispatch.h>
#include <math.h>

static NSURL *RMBusTimeKeyURL(void)
{
    NSURL *support = [[[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory
        inDomains:NSUserDomainMask] lastObject];
    return [[support URLByAppendingPathComponent:@"Bus Time" isDirectory:YES]
        URLByAppendingPathComponent:@"key" isDirectory:NO];
}

NSString *RMBusTimeKey(void)
{
    return [NSString stringWithContentsOfURL:RMBusTimeKeyURL() encoding:NSUTF8StringEncoding error:NULL];
}

BOOL RMSaveBusTimeKey(NSString *key)
{
    key = [key stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSURL *url = RMBusTimeKeyURL();
    NSFileManager *files = [NSFileManager defaultManager];
    if (!key.length) {
        return ![files fileExistsAtPath:url.path] || [files removeItemAtURL:url error:NULL];
    }
    // Ad hoc IPAs do not carry a provisioned Keychain access group.
    NSURL *directory = [url URLByDeletingLastPathComponent];
    if (![files createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:NULL] ||
        ![directory setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:NULL]) {
        return NO;
    }
    NSData *data = [key dataUsingEncoding:NSUTF8StringEncoding];
    return [data writeToURL:url options:NSDataWritingAtomic | NSDataWritingFileProtectionComplete error:NULL];
}

@interface RMBusArrival ()
@property (nonatomic, copy, readwrite) NSString *destination;
@property (nonatomic, copy, readwrite) NSString *distance;
@property (nonatomic, readwrite) NSTimeInterval secondsAtReceipt;
@property (nonatomic, copy) NSString *vehicleID;
@end

@implementation RMBusArrival
@end

NSString *RMBusArrivalTimeText(RMBusArrival *arrival, NSTimeInterval elapsed)
{
    NSTimeInterval seconds = arrival.secondsAtReceipt - elapsed;
    if (!isfinite(seconds)) {
        return arrival.distance;
    }
    return seconds < 60.0 ? @"Due" : [NSString stringWithFormat:@"%ld min", (long)(seconds / 60.0)];
}

static NSString *RMBusString(id value)
{
    return [value isKindOfClass:[NSString class]] ? value : nil;
}

static NSDictionary *RMBusDictionary(id value)
{
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

static NSArray *RMBusArray(id value)
{
    return [value isKindOfClass:[NSArray class]] ? value : nil;
}

static NSString *RMBusText(id value)
{
    NSString *text = [RMBusString(value) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (text.length) {
        return text;
    }
    NSDictionary *wrapped = RMBusDictionary(value);
    if (wrapped) {
        return RMBusText([wrapped objectForKey:@"value"]);
    }
    for (id part in RMBusArray(value)) {
        text = RMBusText(part);
        if (text.length) {
            return text;
        }
    }
    return nil;
}

static NSString *RMQueryValue(NSString *value)
{
    CFStringRef escaped = CFURLCreateStringByAddingPercentEscapes(NULL, (__bridge CFStringRef)value,
        NULL, CFSTR("!*'();:@&=+$,/?%#[]"), kCFStringEncodingUTF8);
    return CFBridgingRelease(escaped);
}

static NSDate *RMBusDate(id value, NSDateFormatter *formatter)
{
    NSString *text = RMBusString(value);
    if (text.length < 20) {
        return nil;
    }
    NSString *zone = [text substringFromIndex:19];
    if ([zone hasPrefix:@"."]) {
        NSRange end = [zone rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"+-Z"]];
        if (end.location == NSNotFound) {
            return nil;
        }
        zone = [zone substringFromIndex:end.location];
    }
    zone = [zone isEqualToString:@"Z"] ? @"+0000" : [zone stringByReplacingOccurrencesOfString:@":" withString:@""];
    return [formatter dateFromString:[[text substringToIndex:19] stringByAppendingString:zone]];
}

static NSArray *RMDecodeBusArrivals(NSData *data, NSString *routeID, NSTimeInterval age)
{
    NSDictionary *response = RMBusDictionary([NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]);
    NSDictionary *service = RMBusDictionary([RMBusDictionary([response objectForKey:@"Siri"]) objectForKey:@"ServiceDelivery"]);
    NSArray *deliveries = RMBusArray([service objectForKey:@"StopMonitoringDelivery"]);
    if (!deliveries.count) {
        return nil;
    }
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyy-MM-dd'T'HH:mm:ssZ";
    NSMutableArray *arrivals = [NSMutableArray array];
    for (id value in deliveries) {
        NSDictionary *delivery = RMBusDictionary(value);
        id status = [delivery objectForKey:@"Status"];
        if (!delivery || (status && [status respondsToSelector:@selector(boolValue)] && ![status boolValue]) ||
            [delivery objectForKey:@"ErrorCondition"]) {
            return nil;
        }
        NSDate *now = RMBusDate([delivery objectForKey:@"ResponseTimestamp"], formatter) ?: RMBusDate([service objectForKey:@"ResponseTimestamp"], formatter);
        if (!now) {
            return nil;
        }
        NSDate *validUntil = RMBusDate([delivery objectForKey:@"ValidUntil"], formatter);
        if (validUntil && [validUntil timeIntervalSinceDate:now] < age) {
            return nil;
        }
        for (id item in RMBusArray([delivery objectForKey:@"MonitoredStopVisit"])) {
            NSDictionary *visit = RMBusDictionary(item);
            NSDictionary *journey = RMBusDictionary([visit objectForKey:@"MonitoredVehicleJourney"]);
            NSDictionary *call = RMBusDictionary([journey objectForKey:@"MonitoredCall"]);
            if (!call || ![RMBusString([journey objectForKey:@"LineRef"]) isEqualToString:routeID]) {
                continue;
            }
            NSString *progress = RMBusString([journey objectForKey:@"ProgressStatus"]);
            NSDate *lastSeen = RMBusDate([visit objectForKey:@"RecordedAtTime"], formatter);
            if ((progress.length && [progress rangeOfString:@"spooking" options:NSCaseInsensitiveSearch].location != NSNotFound) ||
                (lastSeen && [now timeIntervalSinceDate:lastSeen] > 300.0)) {
                continue;
            }
            NSDate *expected = RMBusDate([call objectForKey:@"ExpectedArrivalTime"], formatter) ?: RMBusDate([call objectForKey:@"ExpectedDepartureTime"], formatter);
            NSTimeInterval seconds = expected ? [expected timeIntervalSinceDate:now] - age : INFINITY;
            NSDictionary *distance = RMBusDictionary([RMBusDictionary([call objectForKey:@"Extensions"]) objectForKey:@"Distances"]);
            NSString *presentableDistance = RMBusText([distance objectForKey:@"PresentableDistance"]);
            if (seconds < -45.0 || (!expected && !presentableDistance.length)) {
                continue;
            }
            RMBusArrival *bus = [[RMBusArrival alloc] init];
            bus.destination = RMBusText([journey objectForKey:@"DestinationName"]);
            bus.distance = presentableDistance;
            bus.secondsAtReceipt = seconds;
            bus.vehicleID = RMBusString([journey objectForKey:@"VehicleRef"]);
            [arrivals addObject:bus];
        }
    }
    [arrivals sortUsingComparator:^NSComparisonResult(RMBusArrival *a, RMBusArrival *b) {
        if (a.secondsAtReceipt == b.secondsAtReceipt) {
            return NSOrderedSame;
        }
        return a.secondsAtReceipt < b.secondsAtReceipt ? NSOrderedAscending : NSOrderedDescending;
    }];
    NSMutableSet *vehicles = [NSMutableSet set];
    NSMutableArray *unique = [NSMutableArray arrayWithCapacity:arrivals.count];
    for (RMBusArrival *arrival in arrivals) {
        if (arrival.vehicleID.length) {
            if ([vehicles containsObject:arrival.vehicleID]) {
                continue;
            }
            [vehicles addObject:arrival.vehicleID];
        }
        [unique addObject:arrival];
    }
    return unique;
}

static NSURL *RMBusArrivalsServiceURL(void)
{
    id setting = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"RMBusArrivalsURL"];
    NSURL *url = [setting isKindOfClass:[NSString class]] ? [NSURL URLWithString:setting] : nil;
    if (![url.scheme isEqualToString:@"https"] || !url.host.length ||
        ![url.path isEqualToString:@"/v1/bus-arrivals"] || url.query || url.fragment || url.user || url.password) {
        return nil;
    }
    return url;
}

BOOL RMBusTimeUsesSharedService(void)
{
    return RMBusArrivalsServiceURL() != nil;
}

static NSTimeInterval RMBusRelayAge(NSHTTPURLResponse *response)
{
    NSDictionary *headers = [response allHeaderFields];
    for (NSString *header in headers) {
        if ([header caseInsensitiveCompare:@"X-ReMTA-Feed-Age"] == NSOrderedSame) {
            NSScanner *scanner = [NSScanner scannerWithString:RMBusString([headers objectForKey:header]) ?: @""];
            NSInteger age;
            if ([scanner scanInteger:&age] && [scanner isAtEnd] && age >= 0 && age < 15) {
                return age;
            }
            break;
        }
    }
    return -1.0;
}

void RMLoadBusArrivals(NSString *stopID, NSString *routeID, NSString *direction,
                      void (^completion)(RMBusTimeResult result, NSArray *arrivals))
{
    NSURL *sharedURL = RMBusArrivalsServiceURL();
    NSString *key = sharedURL ? nil : RMBusTimeKey();
    if (!sharedURL && !key.length) {
        completion(RMBusTimeNeedsKey, nil);
        return;
    }
    NSString *stop = RMQueryValue(stopID);
    NSString *route = RMQueryValue(routeID);
    NSString *way = RMQueryValue(direction);
    NSString *address = sharedURL ? [NSString stringWithFormat:@"%@?stop=%@&route=%@&direction=%@",
        sharedURL.absoluteString, stop, route, way] : [NSString stringWithFormat:
        @"https://bustime.mta.info/api/siri/stop-monitoring.json?version=2&OperatorRef=MTA&MonitoringRef=%@&LineRef=%@&DirectionRef=%@&MaximumStopVisits=8&key=%@",
        stop, route, way, RMQueryValue(key)];
    NSURL *url = [NSURL URLWithString:address];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
        cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:12.0];
    [request setValue:@"no-store" forHTTPHeaderField:@"Cache-Control"];
    NSOperationQueue *queue = [[NSOperationQueue alloc] init];
    [NSURLConnection sendAsynchronousRequest:request queue:queue completionHandler:
     ^(NSURLResponse *response, NSData *data, NSError *error) {
        RMBusTimeResult result = RMBusTimeUnavailable;
        NSArray *arrivals = nil;
        if (!error && [response isKindOfClass:[NSHTTPURLResponse class]] &&
            [response.URL.scheme isEqualToString:@"https"] && [response.URL.host isEqualToString:url.host]) {
            NSInteger status = [(NSHTTPURLResponse *)response statusCode];
            if (!sharedURL && (status == 401 || status == 403)) {
                result = RMBusTimeKeyRejected;
            } else if (status == 200 && data.length && data.length <= 256 * 1024) {
                NSTimeInterval age = sharedURL ? RMBusRelayAge((NSHTTPURLResponse *)response) : 0.0;
                arrivals = age >= 0.0 ? RMDecodeBusArrivals(data, routeID, age) : nil;
                result = arrivals ? RMBusTimeAvailable : RMBusTimeUnavailable;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(result, arrivals); });
    }];
}
