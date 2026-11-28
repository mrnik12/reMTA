#import "RMRouteFavorites.h"

static NSString *const RMFavoriteRoutesKey = @"RMStatusFavoriteRoutes";

NSString *RMSubwayFavoriteID(NSString *routeID)
{
    return [@"subway:" stringByAppendingString:routeID];
}

NSString *RMBusFavoriteID(NSString *routeID)
{
    return [@"bus:" stringByAppendingString:routeID];
}

NSArray *RMFavoriteRoutes(void)
{
    return [[NSUserDefaults standardUserDefaults] stringArrayForKey:RMFavoriteRoutesKey] ?: @[];
}

void RMToggleFavoriteRoute(NSString *favoriteID)
{
    NSMutableArray *favorites = [RMFavoriteRoutes() mutableCopy];
    if ([favorites containsObject:favoriteID]) {
        [favorites removeObject:favoriteID];
    } else {
        [favorites addObject:favoriteID];
    }
    [[NSUserDefaults standardUserDefaults] setObject:favorites forKey:RMFavoriteRoutesKey];
}
