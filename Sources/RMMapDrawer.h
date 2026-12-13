#import <UIKit/UIKit.h>
#include <math.h>

typedef NS_ENUM(NSInteger, RMPanelPosition) {
    RMPanelPositionCollapsed,
    RMPanelPositionPartial,
    RMPanelPositionExpanded,
    RMPanelPositionFull
};

static const CGFloat RMPanelHeaderHeight = 44.0;
static const CGFloat RMMapDrawerRowHeight = 48.0;

static inline CGFloat RMPanelHeight(RMPanelPosition position, CGFloat availableHeight)
{
    CGFloat collapsed = MIN(RMPanelHeaderHeight, availableHeight);
    CGFloat partialRows = 2.0;
    CGFloat expandedRows = 3.0;
    if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
        partialRows = MAX(3.0, floor((availableHeight * 0.28 - collapsed) / RMMapDrawerRowHeight));
        expandedRows = MAX(partialRows + 1.0, floor((availableHeight * 0.49 - collapsed) / RMMapDrawerRowHeight));
    }
    CGFloat expanded = MIN(collapsed + expandedRows * RMMapDrawerRowHeight,
                           MAX(collapsed, availableHeight - 88.0));
    if (position == RMPanelPositionCollapsed) {
        return collapsed;
    }
    if (position == RMPanelPositionExpanded) {
        return expanded;
    }
    if (position == RMPanelPositionFull) {
        return availableHeight;
    }
    return MIN(expanded, collapsed + partialRows * RMMapDrawerRowHeight);
}

static inline CGFloat RMDraggedPanelHeight(CGFloat start, CGFloat translation, CGFloat availableHeight)
{
    CGFloat minimum = RMPanelHeight(RMPanelPositionCollapsed, availableHeight);
    return MIN(availableHeight, MAX(minimum, start - translation));
}

static inline RMPanelPosition RMClosestPanelPosition(CGFloat height, CGFloat velocity, CGFloat availableHeight,
                                                    RMPanelPosition current)
{
    CGFloat projected = height - 0.10 * MAX(-500.0, MIN(500.0, velocity));
    RMPanelPosition closest = current;
    for (RMPanelPosition position = RMPanelPositionCollapsed; position <= RMPanelPositionFull; position++) {
        if (fabs(projected - RMPanelHeight(position, availableHeight)) <
            fabs(projected - RMPanelHeight(closest, availableHeight))) {
            closest = position;
        }
    }
    return closest;
}

static inline NSString *RMPanelButtonTitle(RMPanelPosition position)
{
    return position == RMPanelPositionFull ? @"Collapse" :
           position == RMPanelPositionExpanded ? @"Full View" : @"Expand";
}

static inline UIView *RMPanelGrabHandle(void)
{
    UIView *grip = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, 24.0, 11.0)];
    grip.userInteractionEnabled = NO;
    grip.accessibilityElementsHidden = YES;
    for (NSUInteger index = 0; index < 3; index++) {
        UIView *groove = [[UIView alloc] initWithFrame:CGRectMake(0.0, index * 4.0, 24.0, 1.0)];
        groove.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.4];
        UIView *highlight = [[UIView alloc] initWithFrame:CGRectOffset(groove.frame, 0.0, 1.0)];
        highlight.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.48];
        [grip addSubview:groove];
        [grip addSubview:highlight];
    }
    return grip;
}
