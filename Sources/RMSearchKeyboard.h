#import <UIKit/UIKit.h>

static inline CGFloat RMSearchKeyboardBottomInset(UIView *view, CGRect screenFrame)
{
    if (UI_USER_INTERFACE_IDIOM() != UIUserInterfaceIdiomPad) {
        CGRect local = [view convertRect:screenFrame fromView:nil];
        return MAX(0.0, CGRectGetMaxY(view.bounds) - CGRectGetMinY(local));
    }
    UIWindow *window = view.window;
    if (!window) {
        return 0.0;
    }
    CGRect windowFrame = [window convertRect:screenFrame fromWindow:nil];
    CGRect local = [view convertRect:windowFrame fromView:window];
    CGRect overlap = CGRectIntersection(view.bounds, local);
    // Only a keyboard that reaches the bottom should shorten the whole table.
    return !CGRectIsEmpty(overlap) && CGRectGetMaxY(overlap) >= CGRectGetMaxY(view.bounds)
        ? CGRectGetHeight(overlap) : 0.0;
}
