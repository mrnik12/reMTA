#import <CoreLocation/CoreLocation.h>
#import <UIKit/UIKit.h>

extern const CGFloat RMLocationButtonSize;
UIButton *RMMapLocationButton(id target, SEL action);
void RMShowMapLocationMessage(NSString *message);

@interface RMMapLocationRequest : NSObject
- (void)startUsingCachedLocation:(BOOL)useCache completion:(void (^)(CLLocation *fix, NSString *message))completion;
- (void)cancel;
@end
