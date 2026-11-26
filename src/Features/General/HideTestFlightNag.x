// Hide the "It's time to update Instagram Beta" popup on TestFlight IPAs.
// Instagram treats a receipt path ending in sandboxReceipt as a beta install.

#import "../../Utils.h"

%group SCIHideTestFlightNagReceipt
%hook NSBundle
- (NSURL *)appStoreReceiptURL {
    NSURL *url = %orig;
    if (self != [NSBundle mainBundle]) return url;
    if ([url.lastPathComponent isEqualToString:@"sandboxReceipt"]) {
        return [[url URLByDeletingLastPathComponent] URLByAppendingPathComponent:@"receipt"];
    }
    return url;
}
%end
%end

%ctor {
    // Defaults register later, in willFinishLaunching. An unset key stays on.
    id stored = [[NSUserDefaults standardUserDefaults] objectForKey:@"hide_testflight_nag"];
    if (stored == nil || [stored boolValue]) {
        %init(SCIHideTestFlightNagReceipt);
    }
}
