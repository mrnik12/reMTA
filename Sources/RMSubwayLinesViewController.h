#import "RMPlatformUI.h"

@class RMTransitLine;

typedef void (^RMTransitLineSelection)(RMTransitLine *line);

@interface RMSubwayLinesViewController : RMTableViewController

- (instancetype)initWithSelection:(RMTransitLineSelection)selection;

@end
