#import "RMRouteFavorites.h"
#import "RMRouteBulletsView.h"

static NSString *const RMFavoriteRoutesKey = @"RMStatusFavoriteRoutes";

NSString *RMSubwayFavoriteID(NSString *routeID)
{
    return [@"subway:" stringByAppendingString:RMSubwayBaseLine(routeID)];
}

NSString *RMBusFavoriteID(NSString *routeID)
{
    return [@"bus:" stringByAppendingString:routeID];
}

NSArray *RMFavoriteRoutes(void)
{
    NSArray *saved = [[NSUserDefaults standardUserDefaults] stringArrayForKey:RMFavoriteRoutesKey];
    NSMutableOrderedSet *favorites = [NSMutableOrderedSet orderedSetWithCapacity:saved.count];
    for (NSString *key in saved) {
        [favorites addObject:[key hasPrefix:@"subway:"] ? RMSubwayFavoriteID([key substringFromIndex:7]) : key];
    }
    return favorites.array;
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

static NSString *const RMFavoriteSubwayStationsKey = @"RMFavoriteSubwayStations";

NSSet *RMFavoriteSubwayStations(void)
{
    NSArray *ids = [[NSUserDefaults standardUserDefaults] arrayForKey:RMFavoriteSubwayStationsKey];
    return [NSSet setWithArray:ids ?: @[]];
}

void RMToggleFavoriteSubwayStation(NSString *complexID)
{
    NSMutableSet *ids = [RMFavoriteSubwayStations() mutableCopy];
    if ([ids containsObject:complexID]) {
        [ids removeObject:complexID];
    } else {
        [ids addObject:complexID];
    }
    [[NSUserDefaults standardUserDefaults] setObject:ids.allObjects forKey:RMFavoriteSubwayStationsKey];
}
