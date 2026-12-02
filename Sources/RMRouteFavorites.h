#import <Foundation/Foundation.h>

NSString *RMSubwayFavoriteID(NSString *routeID);
NSString *RMBusFavoriteID(NSString *routeID);
NSArray *RMFavoriteRoutes(void);
void RMToggleFavoriteRoute(NSString *favoriteID);

NSArray *RMBusFavoriteStops(void);
NSUInteger RMBusFavoriteStopIndex(NSArray *favorites, NSString *routeID, NSString *stopID, NSString *direction);
NSSet *RMFavoriteSubwayStations(void);
void RMToggleFavoriteSubwayStation(NSString *complexID);
