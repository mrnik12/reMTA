#import <UIKit/UIKit.h>

BOOL RMUsesIOS6UIKit(void);
UIImage *RMFavoriteBarImage(BOOL filled);
UIColor *RMBrushedBarButtonTint(void);
void RMInstallIOS5BarAppearance(void);
void RMStyleMapDrawerBar(UIToolbar *toolbar, UILabel *heading);

// Use iOS 5's per-screen rotation policy for the same device families as the plist.
@interface RMViewController : UIViewController
@end

@interface RMTableViewController : UITableViewController
- (void)setManualRefreshAction:(SEL)action enabled:(BOOL)enabled;
- (void)endManualRefresh;
@end
