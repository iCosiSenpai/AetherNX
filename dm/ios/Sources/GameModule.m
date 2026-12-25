// A game started inside AetherNX Companion (GameModule.h). One game per process: the host cannot be started twice, so once the game starts the process is the game's, and
// closing the game ends the app, as it does in the game's own app. Until then the player can go back to the Companion from the game's settings, and open them again.
#include "GameModule.h"
#if DM_GAME_MODULE
#import <UIKit/UIKit.h>
#import <objc/runtime.h>

int dm_ios_boot_module(NSString *documents, BOOL play);   // main.m
int front_ios_boot_ok(void);
void front_ios_set_leave(void (*leave)(void));
UIViewController *front_ios_root(void);        // front_ios.m, as the ones below
UIInterfaceOrientationMask front_ios_app_orientations(void);
void front_ios_focus_event(int ev);
void front_ios_open_url(NSURL *url);

#define DM_EXPORT __attribute__((used, visibility("default")))
DM_EXPORT const int dm_module_version = DM_MODULE_VERSION;

@interface DmModuleImage : NSObject   // names this image to NSBundle
@end
@implementation DmModuleImage
@end

// The game's sources read their strings, Info.plist values, resources and saved choices from the main bundle and the standard defaults, as an app of their own does. From here on the
// main bundle is the module's and the standard defaults are a suite of the game's, so no two games share a choice and none reads the Companion's
static IMP g_own_bundle, g_own_defaults;   // the Companion's, given back when the player goes back to it
static void take_over(void) {
    static IMP bundle_imp, defaults_imp;
    if (!bundle_imp) {
        NSBundle *bundle = [NSBundle bundleForClass:DmModuleImage.class];
        NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:bundle.bundleIdentifier];
        if (!defaults) { fprintf(stderr, "[RED] module: no defaults suite %s; the game shares the Companion's\n", bundle.bundleIdentifier.UTF8String ?: "(no bundle ID)"); defaults = NSUserDefaults.standardUserDefaults; }
        bundle_imp = imp_implementationWithBlock(^NSBundle *(id self) { (void)self; return bundle; });
        defaults_imp = imp_implementationWithBlock(^NSUserDefaults *(id self) { (void)self; return defaults; });
    }
    g_own_bundle = method_setImplementation(class_getClassMethod(NSBundle.class, @selector(mainBundle)), bundle_imp);
    g_own_defaults = method_setImplementation(class_getClassMethod(NSUserDefaults.class, @selector(standardUserDefaults)), defaults_imp);
}

static enum { NEVER, HERE, LEFT } g_state;
static void (*g_on_leave)(void);
static void leave(void) {
    method_setImplementation(class_getClassMethod(NSBundle.class, @selector(mainBundle)), g_own_bundle);
    method_setImplementation(class_getClassMethod(NSUserDefaults.class, @selector(standardUserDefaults)), g_own_defaults);
    g_state = LEFT;
    g_on_leave();
}
DM_EXPORT void dm_module_on_leave(void (*left)(void)) { g_on_leave = left; front_ios_set_leave(left ? leave : NULL); }

static void press_play(void) {
    NSString *title = [NSBundle.mainBundle objectForInfoDictionaryKey:@"DMTitleID"];
    front_ios_open_url([NSURL URLWithString:[NSString stringWithFormat:@"aethernx-%@://play", title.lowercaseString ?: @"game"]]);
}

DM_EXPORT int dm_module_start(const char *documents, int play) {
    if (g_state == HERE || !documents || !*documents) return 0;
    BOOL again = g_state == LEFT;
    g_state = HERE;
    take_over();
    int ok = again && front_ios_boot_ok() ? 1 : dm_ios_boot_module(@(documents), play != 0);   // what stopped it before (its files) may be here now
    if (again) { if (play) press_play(); return ok; }
    // main.m's scene delegate passes these in the game's own app
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    NSArray<NSNotificationName> *events = @[UISceneWillDeactivateNotification, UISceneDidEnterBackgroundNotification, UISceneWillEnterForegroundNotification, UISceneDidActivateNotification];
    [events enumerateObjectsUsingBlock:^(NSNotificationName name, NSUInteger i, BOOL *stop) {
        (void)stop;
        [nc addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *n) {
            UIScene *scene = n.object;
            if ([scene.session.role isEqualToString:UIWindowSceneSessionRoleApplication]) front_ios_focus_event((int)i);
        }];
    }];
    void dm_session_events_end_quit(void);
    [nc addObserverForName:UIApplicationWillTerminateNotification object:nil queue:nil usingBlock:^(NSNotification *n) { (void)n; dm_session_events_end_quit(); }];
    if (play) press_play();
    return ok;
}
DM_EXPORT void *dm_module_root(void) { return (void *)CFBridgingRetain(front_ios_root()); }
DM_EXPORT unsigned long dm_module_orientations(void) { return front_ios_app_orientations(); }
#endif
