#import <Foundation/Foundation.h>

NSString *RMSubwayFavoriteID(NSString *routeID);
NSString *RMBusFavoriteID(NSString *routeID);
NSArray *RMFavoriteRoutes(void);
void RMToggleFavoriteRoute(NSString *favoriteID);
