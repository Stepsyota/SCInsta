#import "../../InstagramHeaders.h"
#import "../../Settings/SCISettingsViewController.h"
#import <mach-o/dyld.h>
#import <objc/runtime.h>
#import <substrate.h>

// Instagram 434+ moved the profile "three lines" button into IGProfileNavigation.
// The old IGBadgedNavigationButton hook never sees it, so the long press is
// attached wherever the profile-more-button accessibility id shows up.

static const void *SCIProfileMoreLongPressKey = &SCIProfileMoreLongPressKey;
static NSString *const SCIProfileMoreButtonID = @"profile-more-button";

@interface SCIProfileMoreLongPressTarget : NSObject
- (void)handleLongPress:(UILongPressGestureRecognizer *)sender;
@end

@implementation SCIProfileMoreLongPressTarget
+ (instancetype)sharedTarget {
    static SCIProfileMoreLongPressTarget *target;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        target = [SCIProfileMoreLongPressTarget new];
    });
    return target;
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)sender {
    if (sender.state != UIGestureRecognizerStateBegan) return;

    NSLog(@"[SCInsta] Tweak settings gesture activated");
    [SCIUtils showSettingsVC:sender.view.window];
}
@end

static void SCIAddProfileMoreLongPress(UIView *view) {
    if (![view isKindOfClass:[UIView class]]) return;
    if (![view.accessibilityIdentifier isEqualToString:SCIProfileMoreButtonID]) return;

    for (UIGestureRecognizer *gesture in view.gestureRecognizers) {
        if (objc_getAssociatedObject(gesture, SCIProfileMoreLongPressKey)) return;
    }

    NSLog(@"[SCInsta] Adding tweak settings long press on %@", NSStringFromClass(view.class));

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:[SCIProfileMoreLongPressTarget sharedTarget]
                                                                                            action:@selector(handleLongPress:)];
    longPress.minimumPressDuration = 0.5;
    longPress.cancelsTouchesInView = YES;

    for (UIGestureRecognizer *existing in [view.gestureRecognizers copy]) {
        [existing requireGestureRecognizerToFail:longPress];
    }

    [view addGestureRecognizer:longPress];
    objc_setAssociatedObject(longPress, SCIProfileMoreLongPressKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

typedef void (*SCIViewVoidIMP)(id, SEL);

static SCIViewVoidIMP sciOrigLayoutSubviews[4];
static Class sciLayoutClasses[4];
static int sciLayoutClassCount = 0;

static SCIViewVoidIMP SCIOrigLayoutSubviews(id self) {
    Class cls = object_getClass(self);
    while (cls) {
        for (int i = 0; i < sciLayoutClassCount; i++) {
            if (sciLayoutClasses[i] == cls) return sciOrigLayoutSubviews[i];
        }
        cls = class_getSuperclass(cls);
    }
    return NULL;
}

static void SCIHookedLayoutSubviews(id self, SEL _cmd) {
    SCIViewVoidIMP orig = SCIOrigLayoutSubviews(self);
    if (orig) orig(self, _cmd);
    if ([self isKindOfClass:[UIView class]]) SCIAddProfileMoreLongPress((UIView *)self);
}

// A later image can load a Swift subclass of a class we already hooked.
// class_getInstanceMethod then returns our hook; keep the real superclass IMP.
static SCIViewVoidIMP SCIUnhookedLayoutIMP(Class cls) {
    Method method = class_getInstanceMethod(cls, @selector(layoutSubviews));
    SCIViewVoidIMP imp = method ? (SCIViewVoidIMP)method_getImplementation(method) : NULL;
    if (imp != (SCIViewVoidIMP)SCIHookedLayoutSubviews) return imp;

    Class superCls = class_getSuperclass(cls);
    while (superCls) {
        for (int i = 0; i < sciLayoutClassCount; i++) {
            if (sciLayoutClasses[i] == superCls) return sciOrigLayoutSubviews[i];
        }
        superCls = class_getSuperclass(superCls);
    }
    return NULL;
}

static BOOL sciProfileMoreInstallScheduled = NO;

static void SCIInstallProfileMoreClassHooks(void) {
    const char *names[] = {
        "IGProfileNavigation.IGBadgedNavigationButton",
        "_TtC19IGProfileNavigation24IGBadgedNavigationButton",
        "IGBadgedNavigationButton",
    };

    int firstNew = sciLayoutClassCount;
    for (int i = 0; i < 3 && sciLayoutClassCount < 4; i++) {
        Class cls = objc_getClass(names[i]);
        if (!cls) continue;

        BOOL already = NO;
        for (int j = 0; j < sciLayoutClassCount; j++) {
            if (sciLayoutClasses[j] == cls) already = YES;
        }
        if (already) continue;

        int slot = sciLayoutClassCount;
        sciOrigLayoutSubviews[slot] = SCIUnhookedLayoutIMP(cls);
        sciLayoutClasses[slot] = cls;
        sciLayoutClassCount++;
    }

    for (int i = firstNew; i < sciLayoutClassCount; i++) {
        MSHookMessageEx(sciLayoutClasses[i], @selector(layoutSubviews), (IMP)SCIHookedLayoutSubviews, NULL);
        NSLog(@"[SCInsta] Profile menu long-press hook on %@", NSStringFromClass(sciLayoutClasses[i]));
    }
}

static void SCIOnDyldImageAdded(const struct mach_header *mh, intptr_t slide) {
    (void)mh;
    (void)slide;
    if (sciProfileMoreInstallScheduled) return;
    sciProfileMoreInstallScheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        sciProfileMoreInstallScheduled = NO;
        SCIInstallProfileMoreClassHooks();
    });
}

%hook UIView
- (void)setAccessibilityIdentifier:(NSString *)identifier {
    %orig;

    if ([identifier isEqualToString:SCIProfileMoreButtonID]) {
        SCIAddProfileMoreLongPress(self);
    }
}

- (void)didMoveToWindow {
    %orig;

    if (self.window) SCIAddProfileMoreLongPress(self);
}
%end

// Quick access to tweak settings by holding on home tab button
%hook IGTabBarButton
- (void)didMoveToSuperview {
    %orig;

    // Only work on home/feed tab
    if (![self.accessibilityIdentifier isEqualToString:@"mainfeed-tab"]) return;
    
    if ([SCIUtils getBoolPref:@"settings_shortcut"]) {
        UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
        longPress.minimumPressDuration = 0.3;
        
        // Take precidence over existing gesture recognizers
        for (UIGestureRecognizer *existing in self.gestureRecognizers) {
            [existing requireGestureRecognizerToFail:longPress];
        }
        
        [self addGestureRecognizer:longPress];
    }
}
%new - (void)handleLongPress:(UILongPressGestureRecognizer *)sender {
    if (sender.state != UIGestureRecognizerStateBegan) return;

    [SCIUtils showSettingsVC:[self window]];
}
%end

%ctor {
    %init;
    _dyld_register_func_for_add_image(SCIOnDyldImageAdded);
}