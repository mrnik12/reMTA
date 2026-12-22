#import "RMPlatformUI.h"

@class RMSubwayStation;
@class RMTransitLine;
@class RMBusRoute;

@interface RMSubwayAlertViewController : RMTableViewController
- (instancetype)initWithLine:(NSString *)line station:(RMSubwayStation *)station alerts:(NSArray *)alerts;
- (instancetype)initWithTransitLine:(RMTransitLine *)line alerts:(NSArray *)alerts;
- (instancetype)initWithBusRoute:(RMBusRoute *)route alerts:(NSArray *)alerts;
@end
