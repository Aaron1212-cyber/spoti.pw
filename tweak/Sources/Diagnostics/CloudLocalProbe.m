// DIAGNOSTIC ONLY, to be deleted once the CloudLocal Library entry point is chosen.
//
// Three fingers held on the screen for one second record where Spotify's Library is built: the view
// tree, each view's owning view controller, the view controller hierarchy (children, presented,
// navigation stacks, tab bar), bar buttons, scroll views with their delegate and data source classes,
// and the targets and actions of every control. It then asks for a name for the screen and offers the
// text as a file through the share sheet (Save to Files, AirDrop, Mail, Messages).
//
// It hooks nothing of Spotify's and names no Spotify class or selector: UIKit's public API only.
// Which look is running is written at the top of every record. Nothing of the mod changes.
// Threading: main thread only.
#import "Core/SGCore.h"
#import "Diagnostics.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static const void *kProbeInstalledKey = &kProbeInstalledKey;
static NSUInteger sRecordCount;

#pragma mark Hierarchy

static UIViewController *SGProbeOwner(UIView *view) {
    UIResponder *next = view.nextResponder;
    if ([next isKindOfClass:UIViewController.class] && ((UIViewController *)next).viewIfLoaded == view) return (UIViewController *)next;
    return nil;
}

static NSString *SGProbeBarItem(UIBarButtonItem *item) {
    NSMutableString *s = [NSMutableString stringWithFormat:@"%@", item.customView ? NSStringFromClass(item.customView.class) : @"item"];
    if (item.title.length) [s appendFormat:@" title=\"%@\"", item.title];
    if (item.accessibilityLabel.length) [s appendFormat:@" a11y=\"%@\"", item.accessibilityLabel];
    if (item.menu) [s appendString:@" menu"];
    if (item.action) [s appendFormat:@" action=%@ target=%@", NSStringFromSelector(item.action), item.target ? NSStringFromClass([item.target class]) : @"nil"];
    return s;
}

static void SGProbeVC(UIViewController *vc, NSMutableString *out, NSUInteger depth) {
    if (!vc) return;
    NSString *indent = [@"" stringByPaddingToLength:depth * 2 withString:@" " startingAtIndex:0];
    [out appendFormat:@"%@%@", indent, NSStringFromClass(vc.class)];
    if (vc.title.length) [out appendFormat:@" title=\"%@\"", vc.title];
    if (vc.navigationItem.title.length) [out appendFormat:@" navTitle=\"%@\"", vc.navigationItem.title];
    [out appendString:@"\n"];
    if (vc.navigationItem.leftBarButtonItems.count) {
        for (UIBarButtonItem *b in vc.navigationItem.leftBarButtonItems)
            [out appendFormat:@"%@  left: %@\n", indent, SGProbeBarItem(b)];
    }
    if (vc.navigationItem.rightBarButtonItems.count) {
        for (UIBarButtonItem *b in vc.navigationItem.rightBarButtonItems)
            [out appendFormat:@"%@  right: %@\n", indent, SGProbeBarItem(b)];
    }
    for (UIViewController *child in vc.childViewControllers) SGProbeVC(child, out, depth + 1);
    if (vc.presentedViewController) {
        [out appendFormat:@"%@  presented:\n", indent];
        SGProbeVC(vc.presentedViewController, out, depth + 1);
    }
}

static void SGProbeView(UIView *view, NSMutableString *out, NSUInteger depth) {
    if (!view) return;
    NSString *indent = [@"" stringByPaddingToLength:depth * 2 withString:@" " startingAtIndex:0];
    [out appendFormat:@"%@%@", indent, NSStringFromClass(view.class)];
    if (view.accessibilityLabel.length) [out appendFormat:@" a11y=\"%@\"", view.accessibilityLabel];
    if ([view isKindOfClass:UILabel.class]) {
        UILabel *l = (UILabel *)view;
        if (l.text.length) [out appendFormat:@" text=\"%@\"", l.text.length > 80 ? [[l.text substringToIndex:80] stringByAppendingString:@"…"] : l.text];
    }
    if ([view isKindOfClass:UIButton.class]) {
        UIButton *b = (UIButton *)view;
        NSString *t = [b titleForState:UIControlStateNormal];
        if (t.length) [out appendFormat:@" title=\"%@\"", t];
        NSArray *targets = [b allTargets].allObjects;
        for (id t in targets) {
            for (NSString *sel in [b actionsForTarget:t forControlEvent:UIControlEventTouchUpInside])
                [out appendFormat:@" -> %@ %@", NSStringFromClass([t class]), sel];
        }
    }
    UIViewController *owner = SGProbeOwner(view);
    if (owner) [out appendFormat:@" owner=%@", NSStringFromClass(owner.class)];
    if ([view isKindOfClass:UIScrollView.class]) {
        UIScrollView *sv = (UIScrollView *)view;
        if (sv.delegate) [out appendFormat:@" delegate=%@", NSStringFromClass(sv.delegate.class)];
        if ([sv isKindOfClass:UICollectionView.class]) {
            UICollectionView *cv = (UICollectionView *)sv;
            if (cv.dataSource) {
                [out appendFormat:@" dataSource=%@", NSStringFromClass(cv.dataSource.class)];
                if ([cv.dataSource respondsToSelector:@selector(collectionView:numberOfItemsInSection:)]) {
                    NSInteger sections = 1;
                    if ([cv.dataSource respondsToSelector:@selector(numberOfSectionsInCollectionView:)])
                        sections = [cv.dataSource numberOfSectionsInCollectionView:cv];
                    NSInteger total = 0;
                    for (NSInteger s = 0; s < sections; s++)
                        total += [cv.dataSource collectionView:cv numberOfItemsInSection:s];
                    [out appendFormat:@" items=%ld", (long)total];
                }
            }
        }
        if ([sv isKindOfClass:UITableView.class]) {
            UITableView *tv = (UITableView *)sv;
            if (tv.dataSource) [out appendFormat:@" dataSource=%@", NSStringFromClass(tv.dataSource.class)];
        }
    }
    [out appendString:@"\n"];
    for (UIView *sub in view.subviews) SGProbeView(sub, out, depth + 1);
}

#pragma mark Capture

static NSString *SGProbeLook(void) {
    // Use Spoti.pw's actual launch-mode accessor and key (SGKeyRedesign).
    return SGRedesignedUI() ? @"REDESIGNED" : @"NATIVE";
}

static void SGProbeRecord(void) {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"# CloudLocal Library probe\n"];
    [out appendFormat:@"look: %@\n", SGProbeLook()];
    [out appendFormat:@"record: %lu\n", (unsigned long)++sRecordCount];
    [out appendFormat:@"date: %@\n\n", [NSDate date]];

    [out appendString:@"== View controller hierarchy ==\n"];
    UIWindow *key = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) if (w.isKeyWindow) { key = w; break; }
        if (key) break;
    }
    if (!key) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            key = ((UIWindowScene *)scene).windows.firstObject;
            if (key) break;
        }
    }
    UIViewController *root = key.rootViewController;
    while (root.presentedViewController) root = root.presentedViewController;
    SGProbeVC(root, out, 0);

    [out appendString:@"\n== View tree ==\n"];
    SGProbeView(key, out, 0);

    // Prompt for a short name then share.
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"CloudLocal probe"
                                                                   message:@"Name this screen (e.g. library-main)"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"library-main";
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Share" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *name = alert.textFields.firstObject.text;
        if (!name.length) name = [NSString stringWithFormat:@"probe-%lu", (unsigned long)sRecordCount];
        NSString *look = SGProbeLook().lowercaseString;
        NSString *filename = [NSString stringWithFormat:@"cl-probe-%@-%02lu-%@.txt", look, (unsigned long)sRecordCount, name];
        NSURL *tmp = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:filename]];
        [out writeToURL:tmp atomically:YES encoding:NSUTF8StringEncoding error:nil];
        UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[tmp] applicationActivities:nil];
        UIViewController *presenter = key.rootViewController;
        while (presenter.presentedViewController) presenter = presenter.presentedViewController;
        if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad) {
            share.popoverPresentationController.sourceView = presenter.view;
            share.popoverPresentationController.sourceRect = CGRectMake(presenter.view.bounds.size.width/2, presenter.view.bounds.size.height/2, 1, 1);
        }
        [presenter presentViewController:share animated:YES completion:nil];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    UIViewController *presenter = key.rootViewController;
    while (presenter.presentedViewController) presenter = presenter.presentedViewController;
    [presenter presentViewController:alert animated:YES completion:nil];
}

#pragma mark Gesture

@interface SGProbeGestureTarget : NSObject
+ (instancetype)shared;
- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture;
@end

@implementation SGProbeGestureTarget
+ (instancetype)shared {
    static SGProbeGestureTarget *target;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ target = [SGProbeGestureTarget new]; });
    return target;
}
- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) SGProbeRecord();
}
@end

static void SGProbeInstall(void) {
    UIWindow *key = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (w.isKeyWindow) { key = w; break; }
        }
        if (key) break;
    }
    if (!key) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            key = ((UIWindowScene *)scene).windows.firstObject;
            if (key) break;
        }
    }
    if (!key || objc_getAssociatedObject(key, kProbeInstalledKey)) return;

    UILongPressGestureRecognizer *gesture =
        [[UILongPressGestureRecognizer alloc] initWithTarget:[SGProbeGestureTarget shared]
                                                      action:@selector(handleLongPress:)];
    gesture.numberOfTouchesRequired = 3;
    gesture.minimumPressDuration = 1.0;
    gesture.allowableMovement = 30.0;
    gesture.cancelsTouchesInView = NO;
    gesture.delaysTouchesBegan = NO;
    gesture.delaysTouchesEnded = NO;
    [key addGestureRecognizer:gesture];
    objc_setAssociatedObject(key, kProbeInstalledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

__attribute__((constructor)) static void SGProbeCtor(void) {
    // Install after the first window appears and again when Spotify returns to the foreground.
    if (NSClassFromString(@"UIApplication")) {
        [[NSNotificationCenter defaultCenter] addObserverForName:UIWindowDidBecomeKeyNotification
                                                          object:nil queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(NSNotification *note) { SGProbeInstall(); }];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(NSNotification *note) { SGProbeInstall(); }];
    }
    SGLog(@"cloudlocal probe armed: hold three fingers on the screen for one second");
}
