#import "RMBusRoutes.h"
#import <UIKit/UIKit.h>
#import "RMTransitMap.h"
#import <dispatch/dispatch.h>

@interface RMBusRoute ()
@property (nonatomic, copy, readwrite) NSString *routeID;
@property (nonatomic, copy, readwrite) NSString *code;
@property (nonatomic, copy, readwrite) NSString *name;
@property (nonatomic, copy, readwrite) NSString *searchText;
@property (nonatomic, readwrite) NSUInteger mapIndex;
@property (nonatomic, readwrite) NSUInteger mapColor;
@property (nonatomic, readwrite) NSUInteger badgeColor;
@property (nonatomic, readwrite) NSUInteger badgeTextColor;
@property (nonatomic, copy) NSArray *directionSummaries;
@end

@implementation RMBusRoute

- (NSArray *)stopGroups
{
    NSString *path = [[NSBundle mainBundle] pathForResource:self.routeID ofType:@"plist" inDirectory:@"BusStops"];
    return path ? [NSArray arrayWithContentsOfFile:path] : nil;
}

@end

static UIColor *RMBusBadgeColor(NSUInteger rgb)
{
    return [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0 green:((rgb >> 8) & 255) / 255.0
                            blue:(rgb & 255) / 255.0 alpha:1.0];
}

UIImage *RMBusRouteBadgeImage(RMBusRoute *route)
{
    if (!route) {
        return nil;
    }
    static NSCache *badges;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        badges = [[NSCache alloc] init];
        badges.countLimit = 64;
    });
    UIImage *image = [badges objectForKey:route.routeID];
    if (image) {
        return image;
    }
    CGSize size = CGSizeMake(42.0, 22.0);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0.0);
    [RMBusBadgeColor(route.badgeColor) setFill];
    [[UIBezierPath bezierPathWithRoundedRect:(CGRect){CGPointZero, size} cornerRadius:3.0] fill];
    [RMBusBadgeColor(route.badgeTextColor) setFill];
    UIFont *font = [UIFont boldSystemFontOfSize:13.0];
    CGFloat fontSize = font.pointSize;
    CGSize text = [route.code sizeWithFont:font minFontSize:8.0 actualFontSize:&fontSize forWidth:38.0
                             lineBreakMode:UILineBreakModeTailTruncation];
    [route.code drawAtPoint:CGPointMake(floor((size.width - text.width) / 2.0),
                                       floor((size.height - text.height) / 2.0))
                   forWidth:38.0 withFont:[font fontWithSize:fontSize] lineBreakMode:UILineBreakModeTailTruncation];
    image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    if (image) {
        [badges setObject:image forKey:route.routeID];
    }
    return image;
}

NSArray *RMBusRoutes(void)
{
    static NSArray *routes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [[NSBundle mainBundle] pathForResource:@"MTABusRoutes" ofType:@"plist"];
        NSArray *catalog = path ? [NSArray arrayWithContentsOfFile:path] : nil;
        NSMutableArray *items = [NSMutableArray arrayWithCapacity:catalog.count];
        for (NSDictionary *record in catalog) {
            RMBusRoute *route = [[RMBusRoute alloc] init];
            route.routeID = [record objectForKey:@"id"];
            NSString *catalogCode = [record objectForKey:@"code"];
            route.code = [catalogCode hasSuffix:@"-SBS"] ?
                [[catalogCode substringToIndex:catalogCode.length - @"-SBS".length] stringByAppendingString:@"+"] :
                catalogCode;
            route.name = [record objectForKey:@"name"];
            route.mapIndex = [[record objectForKey:@"mapIndex"] unsignedIntegerValue];
            route.mapColor = [[record objectForKey:@"mapColor"] unsignedIntegerValue];
            route.badgeColor = [([record objectForKey:@"badgeColor"] ?: @0x0039A6) unsignedIntegerValue];
            route.badgeTextColor = [([record objectForKey:@"badgeTextColor"] ?: @0xFFFFFF) unsignedIntegerValue];
            route.directionSummaries = [record objectForKey:@"directions"];
            NSString *localID = [route.routeID componentsSeparatedByString:@"_"].lastObject;
            NSString *service = [localID hasSuffix:@"+"] ? @"SBS Select Bus Service" : @"";
            route.searchText = [NSString stringWithFormat:@"%@ %@ %@ %@ %@ %@",
                route.code, catalogCode, localID, route.name, [record objectForKey:@"description"], service];
            [items addObject:route];
        }
        routes = [items copy];
    });
    return routes;
}

NSString *RMBusTravelDirection(RMBusRoute *route, NSDictionary *group, NSString *stopID)
{
    NSArray *stops = [group objectForKey:@"stops"];
    if (!stops) {
        for (NSDictionary *candidate in [route stopGroups]) {
            if ([[candidate objectForKey:@"direction"] isEqual:[group objectForKey:@"direction"]]) {
                stops = [candidate objectForKey:@"stops"];
                break;
            }
        }
    }
    for (NSUInteger i = 0; i < stops.count; i++) {
        NSArray *current = [stops objectAtIndex:i];
        if (![[current objectAtIndex:0] isEqual:stopID] || stops.count < 2) {
            continue;
        }
        NSArray *from = i + 1 < stops.count ? current : [stops objectAtIndex:i - 1];
        NSArray *to = i + 1 < stops.count ? [stops objectAtIndex:i + 1] : current;
        MKMapPoint a = MKMapPointForCoordinate(CLLocationCoordinate2DMake(
            [[from objectAtIndex:2] doubleValue], [[from objectAtIndex:3] doubleValue]));
        MKMapPoint b = MKMapPointForCoordinate(CLLocationCoordinate2DMake(
            [[to objectAtIndex:2] doubleValue], [[to objectAtIndex:3] doubleValue]));
        double dx = b.x - a.x, dy = a.y - b.y;
        if (hypot(dx, dy) < 8.0) {
            return nil;
        }
        return fabs(dy) >= fabs(dx) ? (dy > 0 ? @"Northbound" : @"Southbound") :
            (dx > 0 ? @"Eastbound" : @"Westbound");
    }
    return nil;
}

typedef struct {
    int32_t x, y;
    uint32_t stopID, nameOffset;
    uint16_t firstLink, linkCount;
} RMBusStopRecord;

typedef struct {
    uint16_t routeIndex;
    uint8_t groupIndex, reserved;
} RMBusStopLink;

@interface RMBusMapStop ()
@property (nonatomic, copy) NSData *serviceLinks;
@end

@implementation RMBusMapStop

- (NSArray *)routeDirections
{
    NSArray *routes = RMBusRoutes();
    NSMutableArray *directions = [NSMutableArray array];
    const RMBusStopLink *links = self.serviceLinks.bytes;
    for (NSUInteger index = 0; index < self.serviceLinks.length / sizeof(*links); index++) {
        if (links[index].routeIndex >= routes.count) {
            continue;
        }
        RMBusRoute *route = [routes objectAtIndex:links[index].routeIndex];
        NSArray *groups = route.directionSummaries ?: [route stopGroups];
        if (links[index].groupIndex < groups.count) {
            NSDictionary *group = [groups objectAtIndex:links[index].groupIndex];
            [directions addObject:@{
                @"route": route,
                @"direction": [group objectForKey:@"direction"],
                @"terminal": [group objectForKey:@"terminal"]
            }];
        }
    }
    return directions;
}

@end

typedef struct {
    const RMBusStopRecord *stop;
    double cellDistance, centerDistance;
} RMBusStopCandidate;

static int RMCompareBusStopCandidates(const void *first, const void *second)
{
    const RMBusStopCandidate *a = first, *b = second;
    if (a->centerDistance != b->centerDistance) {
        return a->centerDistance < b->centerDistance ? -1 : 1;
    }
    return (a->stop->stopID > b->stop->stopID) - (a->stop->stopID < b->stop->stopID);
}

NSArray *RMBusNearbyStops(MKMapRect area)
{
    return RMBusNearbyStopsIncluding(area, nil);
}

NSArray *RMBusNearbyStopsIncluding(MKMapRect area, NSSet *stopIDs)
{
    if (MKMapRectIsNull(area) || MKMapRectIsEmpty(area)) {
        return nil;
    }
    static NSData *data;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [[NSBundle mainBundle] pathForResource:@"MTABusStopIndex" ofType:@"bin"];
        data = path ? [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL] : nil;
    });
    if (data.length < 2 * sizeof(uint32_t)) {
        return nil;
    }
    const uint32_t *header = data.bytes;
    NSUInteger count = header[0], linkCount = header[1], remaining = data.length - 2 * sizeof(uint32_t);
    if (count > remaining / sizeof(RMBusStopRecord)) {
        return nil;
    }
    remaining -= count * sizeof(RMBusStopRecord);
    if (linkCount > remaining / sizeof(RMBusStopLink)) {
        return nil;
    }
    const RMBusStopRecord *stops = (const RMBusStopRecord *)(header + 2);
    const RMBusStopLink *links = (const RMBusStopLink *)(stops + count);
    const char *names = (const char *)(links + linkCount);
    NSUInteger nameLength = remaining - linkCount * sizeof(RMBusStopLink);

    MKMapPoint origin = RMTransitMeshOrigin();
    double left = MKMapRectGetMinX(area) - origin.x, top = MKMapRectGetMinY(area) - origin.y;
    double right = left + area.size.width, bottom = top + area.size.height;
    NSUInteger lower = 0, upper = count;
    while (lower < upper) {
        NSUInteger middle = lower + (upper - lower) / 2;
        if (stops[middle].y < top) {
            lower = middle + 1;
        } else {
            upper = middle;
        }
    }

    // Pick one candidate per cell to spread markers across the viewport.
    enum { columns = 8, rows = 10 };
    RMBusStopCandidate cells[columns * rows] = {{0}};
    RMBusStopCandidate closest = {0};
    NSUInteger closestCell = 0;
    NSMutableArray *extraFavorites = stopIDs.count ? [NSMutableArray array] : nil;
    double dx = area.size.width / columns, dy = area.size.height / rows;
    for (NSUInteger index = lower; index < count && stops[index].y < bottom; index++) {
        const RMBusStopRecord *stop = &stops[index];
        if (stop->x < left || stop->x >= right) {
            continue;
        }
        if (stopIDs.count && [stopIDs containsObject:@(stop->stopID)]) {
            [extraFavorites addObject:[NSValue valueWithPointer:stop]];
        }
        double x = (stop->x - left) / dx, y = (stop->y - top) / dy;
        NSUInteger column = MIN(columns - 1, (NSUInteger)x), row = MIN(rows - 1, (NSUInteger)y);
        double cx = x - column - 0.5, cy = y - row - 0.5;
        double mx = x - columns / 2.0, my = y - rows / 2.0;
        RMBusStopCandidate candidate = {stop, cx * cx + cy * cy, mx * mx + my * my};
        NSUInteger cell = row * columns + column;
        if (!cells[cell].stop || candidate.cellDistance < cells[cell].cellDistance) {
            cells[cell] = candidate;
        }
        if (!closest.stop || candidate.centerDistance < closest.centerDistance) {
            closest = candidate;
            closestCell = cell;
        }
    }
    if (closest.stop) {
        cells[closestCell] = closest;
    }
    NSUInteger found = 0;
    for (NSUInteger index = 0; index < columns * rows; index++) {
        if (cells[index].stop) {
            cells[found++] = cells[index];
        }
    }
    qsort(cells, found, sizeof(cells[0]), RMCompareBusStopCandidates);
    NSMutableOrderedSet *candidates = [NSMutableOrderedSet orderedSetWithCapacity:found];

    for (NSUInteger index = 0; index < found; index++) {
        const RMBusStopRecord *stop = cells[index].stop;
        [candidates addObject:[NSValue valueWithPointer:stop]];
        const RMBusStopRecord *mate = NULL;
        double nearest = 800.0 * 800.0;
        for (NSUInteger i = lower; i < count && stops[i].y < bottom; i++) {
            const RMBusStopRecord *other = &stops[i];
            if (other == stop || other->nameOffset != stop->nameOffset || other->x < left || other->x >= right) {
                continue;
            }
            double x = (double)other->x - stop->x, y = (double)other->y - stop->y;
            double distance = x * x + y * y;
            if (distance < nearest) {
                nearest = distance;
                mate = other;
            }
        }
        if (mate) {
            [candidates addObject:[NSValue valueWithPointer:mate]];
        }
    }
    if (extraFavorites.count) {
        [candidates addObjectsFromArray:extraFavorites];
    }
    NSMutableArray *annotations = [NSMutableArray arrayWithCapacity:candidates.count];
    for (NSValue *candidate in candidates) {
        const RMBusStopRecord *stop = candidate.pointerValue;
        if (stop->nameOffset >= nameLength || (NSUInteger)stop->firstLink + stop->linkCount > linkCount) {
            continue;
        }
        const char *start = names + stop->nameOffset;
        const char *end = memchr(start, 0, nameLength - stop->nameOffset);
        NSString *name = end ? [[NSString alloc] initWithBytes:start length:end - start encoding:NSUTF8StringEncoding] : nil;
        if (!name.length) {
            continue;
        }
        RMBusMapStop *annotation = [[RMBusMapStop alloc] init];
        annotation.stop = @[[NSString stringWithFormat:@"%u", stop->stopID], name];
        annotation.title = name;
        annotation.subtitle = @"Live bus arrivals";
        annotation.coordinate = MKCoordinateForMapPoint(MKMapPointMake(origin.x + stop->x, origin.y + stop->y));
        annotation.serviceLinks = [NSData dataWithBytes:links + stop->firstLink length:stop->linkCount * sizeof(*links)];
        [annotations addObject:annotation];
    }
    return annotations;
}

static NSData *RMBusPoints;
static NSData *RMBusPointFile;
static NSArray *RMBusDrawOrder;
static RMBusMapRange *RMBusRouteRanges;
static RMBusMapRange RMBusColorRanges[RMBusMapColorCount];
static MKMapRect RMBusNetworkBounds;

static void RMLoadBusMap(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray *routes = [RMBusRoutes() sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"mapIndex" ascending:YES]]];
        NSString *path = [[NSBundle mainBundle] pathForResource:@"MTABusGeometry" ofType:@"bin"];
        NSData *file = path ? [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL] : nil;
        NSUInteger header = routes.count * sizeof(uint32_t);
        if (!routes.count || file.length < header || (file.length - header) % (4 * sizeof(float))) {
            return;
        }
        const uint32_t *sizes = file.bytes;
        const float *points = (const float *)((const uint8_t *)file.bytes + header);
        NSUInteger pointCount = (file.length - header) / (2 * sizeof(float));
        NSUInteger first = 0;
        for (NSUInteger index = 0; index < routes.count; index++) {
            NSUInteger segments = sizes[index];
            if (!segments || segments > (pointCount - first) / 2) {
                return;
            }
            first += segments * 2;
        }
        if (first != pointCount) {
            return;
        }
        RMBusRouteRanges = calloc(routes.count, sizeof(RMBusMapRange));
        if (!RMBusRouteRanges) {
            return;
        }
        RMBusDrawOrder = routes;
        RMBusPointFile = file;
        RMBusPoints = [NSData dataWithBytesNoCopy:(void *)points length:RMBusPointFile.length - header freeWhenDone:NO];
        RMBusNetworkBounds = MKMapRectNull;
        MKMapPoint origin = RMTransitMeshOrigin();
        first = 0;
        for (RMBusRoute *route in routes) {
            NSUInteger count = sizes[route.mapIndex] * 2;
            float left = INFINITY, top = INFINITY, right = -INFINITY, bottom = -INFINITY;
            for (NSUInteger index = first; index < first + count; index++) {
                float x = points[2 * index], y = points[2 * index + 1];
                left = MIN(left, x); right = MAX(right, x);
                top = MIN(top, y); bottom = MAX(bottom, y);
            }
            MKMapRect bounds = MKMapRectMake(origin.x + left, origin.y + top, right - left, bottom - top);
            RMBusRouteRanges[route.mapIndex] = (RMBusMapRange){first, count, bounds};
            RMBusMapRange *color = &RMBusColorRanges[route.mapColor];
            if (!color->count) {
                color->first = first;
            }
            color->count += count;
            RMBusNetworkBounds = MKMapRectUnion(RMBusNetworkBounds, bounds);
            first += count;
        }
    });
}

NSData *RMBusMapPoints(void)
{
    RMLoadBusMap();
    return RMBusPoints;
}

NSArray *RMBusMapRoutesInDrawOrder(void)
{
    RMLoadBusMap();
    return RMBusDrawOrder;
}

RMBusMapRange RMBusMapColorRange(NSUInteger color)
{
    RMLoadBusMap();
    return RMBusColorRanges[color];
}

RMBusMapRange RMBusMapRouteRange(RMBusRoute *route)
{
    RMLoadBusMap();
    return route && RMBusRouteRanges ? RMBusRouteRanges[route.mapIndex] : (RMBusMapRange){0, 0, MKMapRectNull};
}

MKMapRect RMBusMapBounds(void)
{
    RMLoadBusMap();
    return RMBusPoints ? RMBusNetworkBounds : RMTransitMapBounds(nil);
}

NSArray *RMBusMapRoutesNear(MKMapPoint point, double radius)
{
    const float *points = RMBusMapPoints().bytes;
    MKMapPoint origin = RMTransitMeshOrigin();
    double x = point.x - origin.x, y = point.y - origin.y;
    NSMutableArray *hits = [NSMutableArray array];
    for (RMBusRoute *route in RMBusRoutes()) {
        RMBusMapRange range = RMBusMapRouteRange(route);
        if (!range.count || !MKMapRectContainsPoint(MKMapRectInset(range.bounds, -radius, -radius), point)) {
            continue;
        }
        double closest = radius * radius;
        for (NSUInteger i = range.first; i < range.first + range.count; i += 2) {
            const float *p = points + 2 * i;
            double dx = p[2] - p[0], dy = p[3] - p[1];
            double px = x - p[0], py = y - p[1];
            double t = MAX(0.0, MIN(1.0, (px * dx + py * dy) / (dx * dx + dy * dy)));
            double sx = px - t * dx, sy = py - t * dy;
            closest = MIN(closest, sx * sx + sy * sy);
        }
        if (closest < radius * radius) {
            [hits addObject:@{ @"route": route, @"distance": @(closest) }];
        }
    }
    [hits sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"distance" ascending:YES]]];
    return [hits valueForKey:@"route"];
}

void RMBusMapColor(NSUInteger index, float rgb[3])
{
    static const float colors[RMBusMapColorCount][3] = {
        {0.13f, 0.41f, 0.72f}, {0.71f, 0.14f, 0.23f}, {0.18f, 0.50f, 0.28f}, {0.58f, 0.26f, 0.68f},
        {0.76f, 0.38f, 0.11f}, {0.06f, 0.48f, 0.53f}, {0.68f, 0.20f, 0.47f}, {0.43f, 0.43f, 0.12f}
    };
    memcpy(rgb, colors[index], sizeof(colors[0]));
}
