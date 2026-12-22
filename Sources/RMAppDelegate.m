#import "RMPlatformUI.h"
#import "RMAppDelegate.h"
#import "RMBusViewController.h"
#import "RMMoreViewController.h"
#import "RMPlaceholderViewController.h"
#import "RMStatusViewController.h"
#import "RMSubwayViewController.h"

@implementation RMAppDelegate

- (UINavigationController *)navigationControllerWithRoot:(UIViewController *)controller
                                                       icon:(NSString *)icon
{
    UINavigationController *navigationController =
        [[UINavigationController alloc] initWithRootViewController:controller];
    navigationController.tabBarItem = [[UITabBarItem alloc] initWithTitle:controller.title
                                                                   image:[UIImage imageNamed:icon]
                                                                     tag:0];
    return navigationController;
}

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
    if (RMUsesIOS6UIKit()) {
        if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPad) {
            // Match the iPhone's blue-gray chrome with UIKit's standard bar artwork.
            UIColor *barTint = [UIColor colorWithRed:109.0 / 255.0 green:132.0 / 255.0
                                               blue:162.0 / 255.0 alpha:1.0];
            [[UINavigationBar appearance] setTintColor:barTint];
            [[UIToolbar appearance] setTintColor:barTint];
        }
    } else {
        RMInstallIOS5BarAppearance();
        [application setStatusBarStyle:UIStatusBarStyleDefault animated:NO];
    }

    RMSubwayViewController *subway = [[RMSubwayViewController alloc] init];
    RMBusViewController *bus = [[RMBusViewController alloc] init];
    RMStatusViewController *status = [[RMStatusViewController alloc] init];
    RMPlaceholderViewController *trip = [[RMPlaceholderViewController alloc] initWithTitle:@"Plan Trip"];
    RMMoreViewController *more = [[RMMoreViewController alloc] init];

    UINavigationController *moreNavigation = [[UINavigationController alloc] initWithRootViewController:more];
    moreNavigation.tabBarItem = [[UITabBarItem alloc] initWithTabBarSystemItem:UITabBarSystemItemMore tag:0];
    if (RMUsesIOS6UIKit()) {
        // Lower the system ellipsis to the visual center of the taller route icons.
        if (UI_USER_INTERFACE_IDIOM() == UIUserInterfaceIdiomPhone) {
            moreNavigation.tabBarItem.imageInsets = UIEdgeInsetsMake(6.0, 0.0, -6.0, 0.0);
        }
    }

    UITabBarController *tabs = [[UITabBarController alloc] init];
    tabs.viewControllers = @[
        [self navigationControllerWithRoot:subway icon:@"TabSubway"],
        [self navigationControllerWithRoot:bus icon:@"TabBus"],
        [self navigationControllerWithRoot:status icon:@"TabStatus"],
        [self navigationControllerWithRoot:trip icon:@"TabTrip"],
        moreNavigation
    ];

    self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    self.window.rootViewController = tabs;
    [self.window makeKeyAndVisible];
    return YES;
}

@end
