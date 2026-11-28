#import <Foundation/Foundation.h>

@class RMSubwayTrip;

@interface RMSubwayJourneyStop : NSObject

@property (nonatomic, copy, readonly) NSString *stopID;
@property (nonatomic, readonly) NSTimeInterval arrival;
@property (nonatomic, readonly) NSTimeInterval departure;
@property (nonatomic, readonly, getter=isSkipped) BOOL skipped;
@property (nonatomic, readonly) BOOL arrivalCertain;
@property (nonatomic, readonly) BOOL departureCertain;

@end

typedef NS_ENUM(NSInteger, RMSubwayTrainPosition) {
    RMSubwayTrainIncoming,
    RMSubwayTrainStopped,
    RMSubwayTrainInTransit
};

@interface RMSubwayJourney : NSObject

@property (nonatomic, copy, readonly) NSArray *stops;
@property (nonatomic, copy, readonly) NSArray *itinerary;
@property (nonatomic, readonly) BOOL completeItinerary;
@property (nonatomic, readonly) NSTimeInterval timestamp;
@property (nonatomic, copy, readonly) NSString *positionStop;
@property (nonatomic, readonly) RMSubwayTrainPosition positionStatus;
@property (nonatomic, readonly) NSTimeInterval positionTimestamp;

+ (instancetype)journeyForTrip:(RMSubwayTrip *)trip data:(NSData *)data;

@end
