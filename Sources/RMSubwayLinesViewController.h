#import <UIKit/UIKit.h>

@class RMTransitLine;

typedef void (^RMTransitLineSelection)(RMTransitLine *line);

@interface RMSubwayLinesViewController : UITableViewController

- (instancetype)initWithSelection:(RMTransitLineSelection)selection;

@end
