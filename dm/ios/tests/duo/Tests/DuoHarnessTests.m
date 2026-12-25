#import <XCTest/XCTest.h>
#import <GameController/GameController.h>
#import <QuartzCore/CAMetalLayer.h>
#import <objc/runtime.h>
#if __has_include(<UIKit/UIHingeInteraction.h>)
#import <UIKit/UIHingeInteraction.h>
#import <UIKit/UIViewReservedRegion.h>
#define DUO_HARNESS_HAS_NATIVE_POSE_API 1
#else
#define DUO_HARNESS_HAS_NATIVE_POSE_API 0
#endif
#import "DmLayout.h"
#import "DmGameMenu.h"
#import "ingame.h"
#import "DuoHarnessRuntime.h"
#import "DmRotation.h"
#include "dm_input.h"
#include "hle.h"
#include <math.h>
#include <stdio.h>

// UIKit stores a frame as center + bounds, so reading back a fractional-width frame can differ from the set rect in the last bits
static BOOL DuoRectsMatch(CGRect a, CGRect b) {
    return fabs(a.origin.x - b.origin.x) < 0.001 && fabs(a.origin.y - b.origin.y) < 0.001 &&
           fabs(a.size.width - b.size.width) < 0.001 && fabs(a.size.height - b.size.height) < 0.001;
}
static BOOL DuoPointsMatch(CGPoint a, CGPoint b) { return fabs(a.x - b.x) < 0.01 && fabs(a.y - b.y) < 0.01; }
void front_picture_shape(int w, int h);   // front_ios.m (dm/host/front.h)
void dm_gamepad_inactive(void);           // DmGamepad.m
void dm_gamepad_menu_open(int on);        // DmGamepad.m
void dm_pad_edit_begin(void (*done)(void));   // DmGamepad.m

static NSArray<GCController *> *gDuoHarnessControllers;
static BOOL gDuoHarnessControllerSwizzleInstalled;
static GCKeyboard *gDuoHarnessKeyboard;
static BOOL gDuoHarnessKeyboardOverride;
static BOOL gDuoHarnessKeyboardSwizzleInstalled;
static UIView *gDuoHarnessReservedRegionView;
static id gDuoHarnessReservedRegion;
static BOOL gDuoHarnessSawIncludeInactiveDivisionQuery;
static NSUInteger gDuoHarnessProbeViewClassSerial;

@interface GCController (DuoHarnessControllerList)
+ (NSArray<GCController *> *)duo_harness_controllers;
@end

@implementation GCController (DuoHarnessControllerList)
+ (NSArray<GCController *> *)duo_harness_controllers {
    @synchronized (GCController.class) {
        if (gDuoHarnessControllers) return gDuoHarnessControllers;
    }
    return [self duo_harness_controllers];
}
@end

@interface GCKeyboard (DuoHarnessKeyboard)
+ (GCKeyboard * _Nullable)duo_harness_coalescedKeyboard;
@end

@implementation GCKeyboard (DuoHarnessKeyboard)
+ (GCKeyboard * _Nullable)duo_harness_coalescedKeyboard {
    @synchronized (GCKeyboard.class) {
        if (gDuoHarnessKeyboardOverride) return gDuoHarnessKeyboard;
    }
    return [self duo_harness_coalescedKeyboard];
}
@end

@interface DuoFakeKeyButton : NSObject
@property (nonatomic, getter=isPressed) BOOL pressed;
@end
@implementation DuoFakeKeyButton
@end

@interface DuoFakeKeyboardInput : NSObject
@property (nonatomic, copy, nullable) GCKeyboardValueChangedHandler keyChangedHandler;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, DuoFakeKeyButton *> *buttons;
- (DuoFakeKeyButton *)buttonForKeyCode:(GCKeyCode)code;
- (void)setKey:(GCKeyCode)code pressed:(BOOL)pressed;
@end
@implementation DuoFakeKeyboardInput
- (instancetype)init {
    if ((self = [super init])) _buttons = [NSMutableDictionary dictionary];
    return self;
}
- (DuoFakeKeyButton *)buttonForKeyCode:(GCKeyCode)code {
    DuoFakeKeyButton *button = _buttons[@(code)];
    if (!button) { button = [DuoFakeKeyButton new]; _buttons[@(code)] = button; }
    return button;
}
- (void)setKey:(GCKeyCode)code pressed:(BOOL)pressed {
    DuoFakeKeyButton *button = [self buttonForKeyCode:code];
    button.pressed = pressed;
    GCKeyboardValueChangedHandler handler = self.keyChangedHandler;
    if (handler) handler((GCKeyboardInput *)self, (GCDeviceButtonInput *)button, code, pressed);
}
@end

@interface DuoFakeKeyboard : NSObject
@property (nonatomic, strong) dispatch_queue_t handlerQueue;
@property (nonatomic, strong) DuoFakeKeyboardInput *keyboardInput;
@property (nonatomic, copy) NSString *vendorName;
@end
@implementation DuoFakeKeyboard
- (instancetype)init {
    if ((self = [super init])) {
        _keyboardInput = [DuoFakeKeyboardInput new];
        _vendorName = @"Magic Keyboard";
    }
    return self;
}
@end

@interface DuoFakeTouch : NSObject
@property (nonatomic) CGPoint point;
@property (nonatomic) NSTimeInterval timestamp;
@property (nonatomic) UITouchType touchType;
- (CGPoint)locationInView:(UIView *)view;
- (UITouchType)type;
@end

@implementation DuoFakeTouch
- (CGPoint)locationInView:(UIView *)view { (void)view; return self.point; }
- (UITouchType)type { return self.touchType; }
@end

// DmGamepad's own methods that the tests call
@interface UIView (DuoGamepadInternals)
- (BOOL)menuTakes:(CGPoint)p;   // the menu button takes a touch here
- (void)fadeMenu;               // the menu button's idle timer
- (void)resetOffsets;           // the layout editor's Reset, Cancel and Done
- (void)editCancel;
- (void)editEnd;
@end

@interface DuoFakeTouchEvent : UIEvent
@property (nonatomic) NSTimeInterval fakeTime;
@end

@implementation DuoFakeTouchEvent
- (UIEventType)type { return UIEventTypeTouches; }
- (NSTimeInterval)timestamp { return self.fakeTime; }
@end

@interface DuoLiveButton : NSObject
@property (nonatomic, getter=isPressed) BOOL pressed;
- (DuoLiveButton *)pressedInput;
@end
@implementation DuoLiveButton
- (DuoLiveButton *)pressedInput { return self; }
@end

typedef void (^DuoLiveHandler)(id<GCDevicePhysicalInput>, id<GCPhysicalInputElement>);

// Live profiles cannot be constructed through GameController's public snapshot API.
@interface DuoLiveInput : NSObject
@property (nonatomic, copy) DuoLiveHandler elementValueDidChangeHandler;
@property (nonatomic, copy) NSDictionary<NSString *, DuoLiveButton *> *buttons;
@property (nonatomic, copy) NSDictionary<NSString *, GCControllerDirectionPad *> *dpads;
- (void)setPressed:(BOOL)pressed button:(NSString *)name;
- (void)moveX:(float)x y:(float)y;
@end
@implementation DuoLiveInput
- (instancetype)init {
    if ((self = [super init])) {
        NSMutableDictionary *buttons = [NSMutableDictionary dictionary];
        for (NSString *name in @[GCInputButtonA, GCInputButtonB, GCInputButtonX, GCInputButtonY,
                                 GCInputLeftShoulder, GCInputRightShoulder, GCInputButtonMenu, GCInputButtonHome])
            buttons[name] = [DuoLiveButton new];
        _buttons = [buttons copy];
        _dpads = @{ GCInputDirectionPad: [GCController controllerWithExtendedGamepad].extendedGamepad.dpad };
    }
    return self;
}
- (void)setPressed:(BOOL)pressed button:(NSString *)name {
    DuoLiveButton *button = self.buttons[name];
    button.pressed = pressed;
    DuoLiveHandler handler = self.elementValueDidChangeHandler;
    if (handler) handler((id)self, (id)button);
}
- (void)moveX:(float)x y:(float)y {
    GCControllerDirectionPad *stick = self.dpads[GCInputDirectionPad];
    [stick setValueForXAxis:x yAxis:y];
    DuoLiveHandler handler = self.elementValueDidChangeHandler;
    if (handler) handler((id)self, (id)stick);
}
@end

@interface DuoLiveController : NSObject
@property (nonatomic, copy) NSString *productCategory;
@property (nonatomic, readonly) NSString *vendorName;
@property (nonatomic, readonly) GCExtendedGamepad *extendedGamepad;
@property (nonatomic, readonly) GCMotion *motion;
@property (nonatomic, readonly) DuoLiveInput *input;
@property (nonatomic) GCControllerPlayerIndex playerIndex;
- (instancetype)initWithCategory:(NSString *)category;
@end
@implementation DuoLiveController
- (instancetype)initWithCategory:(NSString *)category {
    if ((self = [super init])) {
        _productCategory = [category copy];
        _input = [DuoLiveInput new];
        _playerIndex = GCControllerPlayerIndexUnset;
    }
    return self;
}
- (NSString *)vendorName { return self.productCategory; }
- (GCExtendedGamepad *)extendedGamepad { return nil; }
- (GCMotion *)motion { return nil; }
- (GCDeviceLight *)light { return nil; }
@end

#if DUO_HARNESS_HAS_NATIVE_POSE_API
@interface DuoFakeHinge : NSObject
@property (nonatomic) NSInteger status;
@property (nonatomic) CGFloat angle;
@end
@implementation DuoFakeHinge
@end

@interface DuoFakeReservedRegion : NSObject
@property (nonatomic) CGRect frame;
@property (nonatomic) UIEdgeInsets margins;
@property (nonatomic, strong) id identifier;
@property (nonatomic, strong) id kind;
@property (nonatomic, getter=isActive) BOOL active;
@end
@implementation DuoFakeReservedRegion
@end

@interface UIViewController (DuoHarnessNativeHingeCallback)
- (void)hingeChanged:(id _Nullable)hinge;
- (void)startGame;
@end

static NSArray<UIViewReservedRegion *> *DuoHarnessReservedRegionsForProbeView(
    id view, SEL selector, UIViewReservedRegionKind *kind, UIViewReservedRegionQueryOptions options) API_AVAILABLE(ios(27.1)) {
    (void)selector;
    (void)kind;
    if (view == gDuoHarnessReservedRegionView) {
        if (options & UIViewReservedRegionQueryOptionsIncludeInactive) {
            gDuoHarnessSawIncludeInactiveDivisionQuery = YES;
            return gDuoHarnessReservedRegion ? @[(UIViewReservedRegion *)gDuoHarnessReservedRegion] : @[];
        }
        return @[];
    }
    return @[];
}

static Class DuoHarnessInstallReservedRegionProbe(UIView *view) API_AVAILABLE(ios(27.1)) {
    Class originalClass = object_getClass(view);
    char className[96];
    snprintf(className, sizeof(className), "DuoHarnessReservedRegionProbe%lu", (unsigned long)++gDuoHarnessProbeViewClassSerial);
    Class probeClass = objc_allocateClassPair(originalClass, className, 0);
    if (!probeClass) return Nil;
    Method queryMethod = class_getInstanceMethod(UIView.class, @selector(reservedRegionsOfKind:options:));
    if (!queryMethod || !class_addMethod(probeClass, @selector(reservedRegionsOfKind:options:),
                                         (IMP)DuoHarnessReservedRegionsForProbeView, method_getTypeEncoding(queryMethod))) {
        objc_disposeClassPair(probeClass);
        return Nil;
    }
    objc_registerClassPair(probeClass);
    object_setClass(view, probeClass);
    return originalClass;
}

#endif

@interface DuoHarnessTests : XCTestCase
@property (nonatomic, strong) id savedLayout;
@property (nonatomic, strong) NSDictionary<NSString *, id> *savedPadCustom;
@property (nonatomic) BOOL controllerListOverridden;
@property (nonatomic) BOOL keyboardOverridden;
- (void)setHarnessControllers:(NSArray<GCController *> * _Nullable)controllers notification:(NSNotificationName _Nullable)notification;
- (void)setHarnessKeyboard:(DuoFakeKeyboard * _Nullable)keyboard notification:(NSNotificationName _Nullable)notification object:(id _Nullable)object;
- (UIViewController *)harnessRootViewController;
- (CGPoint)faceAIn:(DmLayout)layout bounds:(CGRect)bounds;
- (void)waitForView:(UIView *)view hidden:(BOOL)hidden;
@end

// The touch controls' saved options besides the layout (DmGamepad.m)
static NSArray<NSString *> *DuoPadPreferenceKeys(void) {
    return @[@"DmPadSwapFace", @"DmPadShow", @"DmPadScale", @"DmPadOpacity", @"DmPadHidden", @"DmPadOffsets"];
}

@implementation DuoHarnessTests
- (void)setUp {
    [super setUp];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    self.savedLayout = [defaults objectForKey:@"DmPadLayout"];
    NSMutableDictionary *savedCustom = [NSMutableDictionary dictionary];
    for (NSString *key in DuoPadPreferenceKeys()) {
        id val = [defaults objectForKey:key];
        if (val) savedCustom[key] = val;
        [defaults removeObjectForKey:key];
    }
    self.savedPadCustom = savedCustom;
    [defaults setObject:@1 forKey:@"DmPadLayout"];
    [self setHarnessControllers:@[] notification:GCControllerDidDisconnectNotification];
    [self setHarnessKeyboard:nil notification:GCKeyboardDidDisconnectNotification object:nil];
    duo_harness_clear();
}

- (void)tearDown {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (self.savedLayout) [defaults setObject:self.savedLayout forKey:@"DmPadLayout"];
    else [defaults removeObjectForKey:@"DmPadLayout"];
    for (NSString *key in DuoPadPreferenceKeys()) {
        id val = self.savedPadCustom[key];
        if (val) [defaults setObject:val forKey:key];
        else [defaults removeObjectForKey:key];
    }
    if (self.keyboardOverridden) {
        @synchronized (GCKeyboard.class) {
            Method original = class_getClassMethod(GCKeyboard.class, @selector(coalescedKeyboard));
            Method replacement = class_getClassMethod(GCKeyboard.class, @selector(duo_harness_coalescedKeyboard));
            method_exchangeImplementations(original, replacement);
            gDuoHarnessKeyboard = nil;
            gDuoHarnessKeyboardOverride = NO;
            gDuoHarnessKeyboardSwizzleInstalled = NO;
        }
        self.keyboardOverridden = NO;
    }
    if (self.controllerListOverridden) {
        @synchronized (GCController.class) {
            Method original = class_getClassMethod(GCController.class, @selector(controllers));
            Method replacement = class_getClassMethod(GCController.class, @selector(duo_harness_controllers));
            method_exchangeImplementations(original, replacement);
            gDuoHarnessControllers = nil;
            gDuoHarnessControllerSwizzleInstalled = NO;
        }
        self.controllerListOverridden = NO;
    }
    [super tearDown];
}

- (void)setHarnessControllers:(NSArray<GCController *> * _Nullable)controllers notification:(NSNotificationName _Nullable)notification {
    @synchronized (GCController.class) {
        if (!gDuoHarnessControllerSwizzleInstalled) {
            Method original = class_getClassMethod(GCController.class, @selector(controllers));
            Method replacement = class_getClassMethod(GCController.class, @selector(duo_harness_controllers));
            method_exchangeImplementations(original, replacement);
            gDuoHarnessControllerSwizzleInstalled = YES;
            self.controllerListOverridden = YES;
        }
        gDuoHarnessControllers = [controllers copy];
    }
    if (notification) [[NSNotificationCenter defaultCenter] postNotificationName:notification object:nil];
}

- (void)setHarnessKeyboard:(DuoFakeKeyboard * _Nullable)keyboard notification:(NSNotificationName _Nullable)notification object:(id _Nullable)object {
    @synchronized (GCKeyboard.class) {
        if (!gDuoHarnessKeyboardSwizzleInstalled) {
            Method original = class_getClassMethod(GCKeyboard.class, @selector(coalescedKeyboard));
            Method replacement = class_getClassMethod(GCKeyboard.class, @selector(duo_harness_coalescedKeyboard));
            method_exchangeImplementations(original, replacement);
            gDuoHarnessKeyboardSwizzleInstalled = YES;
            self.keyboardOverridden = YES;
        }
        gDuoHarnessKeyboard = (GCKeyboard *)keyboard;
        gDuoHarnessKeyboardOverride = YES;
    }
    if (notification) [[NSNotificationCenter defaultCenter] postNotificationName:notification object:object];
}

- (void)waitForView:(UIView *)view hidden:(BOOL)hidden {
    NSPredicate *predicate = [NSPredicate predicateWithBlock:^BOOL(UIView *candidate, NSDictionary *bindings) {
        (void)bindings;
        return candidate.hidden == hidden;
    }];
    XCTNSPredicateExpectation *expectation = [[XCTNSPredicateExpectation alloc] initWithPredicate:predicate object:view];
    XCTAssertEqual([XCTWaiter waitForExpectations:@[expectation] timeout:5.0], XCTWaiterResultCompleted);
}

- (void)deliverSnapshotChangeFor:(GCController *)controller button:(GCControllerButtonInput *)button value:(float)value {
    [button setValue:value];
    GCExtendedGamepad *profile = controller.extendedGamepad;
    GCExtendedGamepadValueChangedHandler handler = profile.valueChangedHandler;
    if (handler) handler(profile, button);
}

- (void)testPortraitSeparatesAcrossHingeStatesAndUsesNativeDivision {
    CGRect landscape = CGRectMake(0, 0, 844, 390);
    DmLayout overlay = dm_layout(landscape, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);
    XCTAssertFalse(overlay.separated);
    XCTAssertTrue(CGRectEqualToRect(overlay.controls, landscape));
    XCTAssertEqualWithAccuracy(overlay.game.size.width / overlay.game.size.height, 16.0 / 9.0, 0.001);

    CGRect portrait = CGRectMake(0, 0, 390, 844);
    UIEdgeInsets safe = UIEdgeInsetsMake(59, 0, 34, 0);
    CGRect division = CGRectMake(0, 400, 390, 24);
    DmLayout separated = dm_layout(portrait, safe, NO, division, DM_PICTURE_16_9);
    XCTAssertTrue(separated.separated, @"Portrait uses a valid native horizontal division even with no confirmed hinge state");
    XCTAssertEqualWithAccuracy(CGRectGetMinY(separated.game), 119, 1);
    XCTAssertLessThanOrEqual(CGRectGetMaxY(separated.game), CGRectGetMinY(division));
    XCTAssertTrue(CGRectEqualToRect(separated.controls, CGRectMake(0, 424, 390, 420)));
    XCTAssertLessThanOrEqual(CGRectGetMaxY(separated.game), CGRectGetMinY(separated.controls), @"Video and controls must not overlap");

    DmLayout clipped = dm_layout(portrait, safe, NO, CGRectMake(-50, 400, 500, 24), DM_PICTURE_16_9);
    XCTAssertTrue(clipped.separated, @"A division that partially overlaps the view still separates its visible panels");
    XCTAssertEqualWithAccuracy(CGRectGetMinY(clipped.controls), 424, 0.001);
    XCTAssertEqualWithAccuracy(clipped.controls.size.width, portrait.size.width, 0.001);
    DmLayout flat = dm_layout(portrait, safe, NO, CGRectMake(0, 300, 390, 0), DM_PICTURE_16_9);
    XCTAssertTrue(flat.separated, @"A zero-height native division remains a useful split boundary");
    XCTAssertEqualWithAccuracy(CGRectGetMinY(flat.controls), 300, 0.001, @"Prefer a valid native split away from the fallback midpoint");
    XCTAssertLessThanOrEqual(CGRectGetMaxY(flat.game), 300);
    XCTAssertTrue(dm_layout(portrait, safe, YES, division, DM_PICTURE_16_9).separated, @"A partially-open display can use the same portrait split");
    XCTAssertTrue(dm_layout(portrait, safe, NO, CGRectNull, DM_PICTURE_16_9).separated, @"Portrait without a division still uses a midpoint split");
    XCTAssertTrue(dm_layout(portrait, safe, YES, CGRectMake(500, 400, 500, 24), DM_PICTURE_16_9).separated, @"Invalid native regions fall back to a portrait split");
    XCTAssertTrue(dm_layout(portrait, safe, NO, CGRectMake(180, 0, 24, 844), DM_PICTURE_16_9).separated, @"A vertical region falls back to a portrait split");
}

- (void)testPortraitFallbackFitsVideoAndControlsWithinSafeAreasAtNarrowSizes {
    const CGRect sizes[] = {CGRectMake(0, 0, 390, 844), CGRectMake(0, 0, 320, 568)};
    const UIEdgeInsets insets[] = {UIEdgeInsetsMake(59, 0, 34, 0), UIEdgeInsetsMake(50, 0, 24, 0)};
    for (NSUInteger i = 0; i < 2; i++) {
        CGRect bounds = sizes[i];
        CGFloat splitY = CGRectGetMidY(bounds);
        CGRect safe = UIEdgeInsetsInsetRect(bounds, insets[i]);
        DmLayout layout = dm_layout(bounds, insets[i], NO, CGRectNull, DM_PICTURE_16_9);
        XCTAssertTrue(layout.separated);
        XCTAssertTrue(CGRectEqualToRect(layout.controls, CGRectMake(0, splitY, bounds.size.width, bounds.size.height - splitY)));
        XCTAssertEqualWithAccuracy(layout.game.size.width / layout.game.size.height, 16.0 / 9.0, 0.001);
        XCTAssertGreaterThanOrEqual(CGRectGetMinY(layout.game), CGRectGetMinY(safe));
        XCTAssertLessThanOrEqual(CGRectGetMaxY(layout.game), splitY);
        XCTAssertLessThanOrEqual(CGRectGetMaxY(layout.game), CGRectGetMinY(layout.controls), @"The midpoint boundary leaves no video/control overlap");
    }
}

- (void)testLandscapeUsesOverlayExceptForPartiallyOpenNativeDivision {
    CGRect bounds = CGRectMake(0, 0, 844, 390);
    DmLayout overlay = dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);
    XCTAssertFalse(overlay.separated);
    XCTAssertTrue(CGRectEqualToRect(overlay.controls, bounds));
    XCTAssertTrue(CGRectEqualToRect(overlay.game, dm_aspect_fit(bounds, DM_PICTURE_16_9)));
    XCTAssertFalse(dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectMake(0, 180, 844, 24), DM_PICTURE_16_9).separated,
                   @"A fully-open landscape display retains the overlay layout");
    CGRect division = CGRectMake(0, 180, 844, 24);
    DmLayout separated = dm_layout(bounds, UIEdgeInsetsZero, YES, division, DM_PICTURE_16_9);
    XCTAssertTrue(separated.separated,
                  @"A landscape split still requires a partially-open hinge and a valid native division");
    XCTAssertEqualWithAccuracy(CGRectGetMaxY(separated.game), 180, 1);
    XCTAssertEqualWithAccuracy(CGRectGetMinY(separated.controls), 204, 0.001,
                               @"Keep the full reserved gap between video and controls");
    XCTAssertLessThanOrEqual(CGRectGetMaxY(separated.game), CGRectGetMinY(separated.controls));
}

- (void)testPortraitWithoutHingeStatusStillSplitsVideoAboveControls {
    DmLayout layout = dm_layout(CGRectMake(0, 0, 390, 844), UIEdgeInsetsMake(59, 0, 34, 0), NO, CGRectNull, DM_PICTURE_16_9);
    XCTAssertTrue(layout.separated);
    XCTAssertTrue(CGRectEqualToRect(layout.controls, CGRectMake(0, 422, 390, 422)));
    XCTAssertLessThanOrEqual(CGRectGetMaxY(layout.game), CGRectGetMinY(layout.controls));
}

- (void)testPortraitControlsUseAnchoredGroupsWithASeparatedThreeDimensionalLeftPair {
    struct { CGRect bounds; UIEdgeInsets insets; CGRect division; } cases[] = {
        {CGRectMake(0, 0, 669, 951), UIEdgeInsetsMake(62, 0, 34, 0), CGRectMake(0, 455.5, 669, 40)},
        {CGRectMake(0, 0, 390, 844), UIEdgeInsetsMake(59, 0, 34, 0), CGRectNull},
        {CGRectMake(0, 0, 320, 568), UIEdgeInsetsMake(50, 0, 24, 0), CGRectNull},
    };
    for (NSUInteger i = 0; i < sizeof cases / sizeof cases[0]; i++) {
        CGRect bounds = cases[i].bounds;
        DmLayout layout = [self portraitControlLayoutForBounds:bounds insets:cases[i].insets division:cases[i].division];
        XCTAssertTrue(layout.separated, @"Portrait case %lu must expose a controls panel", (unsigned long)i);
        XCTAssertLessThanOrEqual(CGRectGetMaxY(layout.game), CGRectGetMinY(layout.controls),
                                 @"Video and controls must remain disjoint in portrait case %lu", (unsigned long)i);
        UIView *pad = [self padForLayout:layout bounds:bounds];

        CGRect lower = layout.controls;
        CGFloat u = MIN(MIN(lower.size.height / 430.0, lower.size.width / 700.0), 1.3);
        CGPoint leftAnchor = CGPointMake(CGRectGetMinX(lower) + 0.28 * lower.size.width,
                                         CGRectGetMinY(lower) + 0.58 * lower.size.height);
        CGPoint rightAnchor = CGPointMake(CGRectGetMinX(lower) + 0.72 * lower.size.width, leftAnchor.y);
        CGRect stickRing = [self largestShapePathBoundsInLayer:pad.layer];
        CGPoint renderedStick = CGPointMake(CGRectGetMidX(stickRing), CGRectGetMidY(stickRing));
        CGPoint expectedStick = CGPointMake(leftAnchor.x - (48 * u + 6 * u), leftAnchor.y);
        XCTAssertEqualWithAccuracy(renderedStick.x, expectedStick.x, 0.5,
                                   @"The 3D joystick should sit left of the D-pad with their pair centered at the left anchor (case %lu)", (unsigned long)i);
        XCTAssertEqualWithAccuracy(renderedStick.y, expectedStick.y, 0.5);

        CGPoint faces = [self faceDiamondCenterInPad:pad];
        XCTAssertEqualWithAccuracy(faces.x, rightAnchor.x, 0.5,
                                   @"The ABXY diamond should be centered at the right portrait anchor (case %lu)", (unsigned long)i);
        XCTAssertEqualWithAccuracy(faces.y, rightAnchor.y, 0.5);

        CGPoint dpadCenter = CGPointMake(leftAnchor.x + (77 * u + 6 * u), leftAnchor.y);
        CGFloat artGap = dpadCenter.x - 48 * u - CGRectGetMaxX(stickRing);
        XCTAssertEqualWithAccuracy(artGap, 12 * u, 0.5,
                                   @"The rendered joystick and D-pad hit center should preserve a 12 scaled-point gap (case %lu)", (unsigned long)i);
        DuoFakeTouch *right = [self touchAt:CGPointMake(dpadCenter.x + 0.6 * 48 * u, dpadCenter.y) time:1];
        [self beginTouches:@[right] onPad:pad];
        XCTAssertEqual(duo_harness_input().buttons, DM_BTN_RIGHT,
                       @"The D-pad hit target should share its specified portrait position (case %lu)", (unsigned long)i);
        [self endTouches:@[right] onPad:pad cancelled:NO];

        XCTAssertGreaterThanOrEqual(CGRectGetMinX(stickRing), CGRectGetMinX(lower) - 0.5,
                                    @"The joystick remains inside the lower safe area (case %lu)", (unsigned long)i);
        XCTAssertLessThanOrEqual(CGRectGetMaxX(stickRing), CGRectGetMaxX(lower) + 0.5,
                                 @"The joystick remains inside the lower safe area (case %lu)", (unsigned long)i);
        XCTAssertGreaterThanOrEqual(faces.x - 77 * u, CGRectGetMinX(lower) - 0.5,
                                    @"The face cluster's expanded targets remain inside the lower safe area (case %lu)", (unsigned long)i);
        XCTAssertLessThanOrEqual(faces.x + 77 * u, CGRectGetMaxX(lower) + 0.5,
                                 @"The face cluster's expanded targets remain inside the lower safe area (case %lu)", (unsigned long)i);
    }
}

- (void)testPortraitStickWithoutDpadCentersOnLeftAnchorAndKeepsDpadInactive {
    CGRect bounds = CGRectMake(0, 0, 390, 844);
    UIEdgeInsets insets = UIEdgeInsetsMake(59, 0, 34, 0);
    DmLayout layout = [self portraitControlLayoutForBounds:bounds insets:insets division:CGRectNull];
    UIView *pad = [self padForLayout:layout bounds:bounds];
    dm_pad_set_control_shown(1, 0);
    [pad layoutIfNeeded];

    CGRect lower = layout.controls;
    CGFloat u = MIN(MIN(lower.size.height / 430.0, lower.size.width / 700.0), 1.3);
    CGPoint leftAnchor = CGPointMake(CGRectGetMinX(lower) + 0.28 * lower.size.width,
                                     CGRectGetMinY(lower) + 0.58 * lower.size.height);
    CGPoint rightAnchor = CGPointMake(CGRectGetMinX(lower) + 0.72 * lower.size.width, leftAnchor.y);
    CGRect stickRing = [self largestShapePathBoundsInLayer:pad.layer];
    XCTAssertEqualWithAccuracy(CGRectGetMidX(stickRing), leftAnchor.x, 0.5,
                               @"With D-pad hidden, the left stick itself occupies the left portrait anchor");
    XCTAssertEqualWithAccuracy(CGRectGetMidY(stickRing), leftAnchor.y, 0.5);
    CGPoint faces = [self faceDiamondCenterInPad:pad];
    XCTAssertEqualWithAccuracy(faces.x, rightAnchor.x, 0.5);
    XCTAssertEqualWithAccuracy(faces.y, rightAnchor.y, 0.5);

    DuoFakeTouch *stick = [self touchAt:leftAnchor time:1];
    [self beginTouches:@[stick] onPad:pad];
    [self moveTouch:stick to:CGPointMake(leftAnchor.x + 30 * u, leftAnchor.y) onPad:pad];
    XCTAssertGreaterThan(duo_harness_input().lx, 0,
                         @"A touch at the visible left stick must drive the left-stick mapping");
    [self endTouches:@[stick] onPad:pad cancelled:NO];

    CGPoint hiddenDpad = CGPointMake(leftAnchor.x + (77 + 6 + 0.6 * 48) * u, leftAnchor.y);
    DuoFakeTouch *dpad = [self touchAt:hiddenDpad time:2];
    [self beginTouches:@[dpad] onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons & DM_BTN_RIGHT, 0,
                   @"A hidden D-pad must not respond at its paired portrait position");
    [self endTouches:@[dpad] onPad:pad cancelled:NO];
}

- (void)testPortraitThreeDimensionalAnchorsKeepStickDpadFaceAndGameTouchesIndependent {
    CGRect bounds = CGRectMake(0, 0, 669, 951);
    UIEdgeInsets insets = UIEdgeInsetsMake(62, 0, 34, 0);
    DmLayout layout = [self portraitControlLayoutForBounds:bounds insets:insets division:CGRectMake(0, 455.5, 669, 40)];
    UIView *pad = [self padForLayout:layout bounds:bounds];
    CGRect lower = layout.controls;
    CGFloat u = MIN(MIN(lower.size.height / 430.0, lower.size.width / 700.0), 1.3);
    CGPoint leftAnchor = CGPointMake(CGRectGetMinX(lower) + 0.28 * lower.size.width,
                                     CGRectGetMinY(lower) + 0.58 * lower.size.height);
    CGPoint stickCenter = CGPointMake(leftAnchor.x - 54 * u, leftAnchor.y);
    CGPoint dpadCenter = CGPointMake(leftAnchor.x + 83 * u, leftAnchor.y);
    CGPoint faceA = CGPointMake(CGRectGetMinX(lower) + 0.72 * lower.size.width + 50 * u, leftAnchor.y);
    CGPoint video = CGPointMake(CGRectGetMidX(layout.game), CGRectGetMidY(layout.game));
    DuoFakeTouch *stick = [self touchAt:stickCenter time:1];
    DuoFakeTouch *right = [self touchAt:CGPointMake(dpadCenter.x + 0.6 * 48 * u, dpadCenter.y) time:1];
    DuoFakeTouch *a = [self touchAt:faceA time:1];
    DuoFakeTouch *game = [self touchAt:video time:1];

    [self beginTouches:@[stick, right, a, game] onPad:pad];
    [self moveTouch:stick to:CGPointMake(stickCenter.x + 30 * u, stickCenter.y) onPad:pad];
    DuoHarnessInput input = duo_harness_input();
    XCTAssertGreaterThan(input.lx, 0, @"The stick touch should remain owned while three other touches begin");
    XCTAssertEqual(input.buttons & (DM_BTN_RIGHT | DM_BTN_A), DM_BTN_RIGHT | DM_BTN_A,
                   @"D-pad and ABXY retain separate button ownership");
    XCTAssertEqual(input.touch_count, 1, @"The game viewport keeps its own touch slot alongside the controls");
    XCTAssertEqualWithAccuracy(input.touches[0].x, 0.5, 0.001);
    XCTAssertEqualWithAccuracy(input.touches[0].y, 0.5, 0.001);
    [self endTouches:@[stick, right, a, game] onPad:pad cancelled:NO];
    input = duo_harness_input();
    XCTAssertEqual(input.buttons, 0);
    XCTAssertEqual(input.touch_count, 0);
}

- (void)testLandscapeControlAnchorsAndMultitouchKeepTheirExistingLayout {
    CGRect bounds = CGRectMake(0, 0, 844, 390);
    DmLayout layout = dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);
    XCTAssertFalse(layout.separated, @"Landscape keeps the overlay layout");
    XCTAssertTrue(CGRectEqualToRect(layout.game, dm_aspect_fit(bounds, DM_PICTURE_16_9)));
    UIView *pad = [self padForLayout:layout bounds:bounds];
    CGFloat u = MIN(bounds.size.height / 430.0, 1.3);
    CGRect stickRing = [self largestShapePathBoundsInLayer:pad.layer];
    XCTAssertEqualWithAccuracy(CGRectGetMidX(stickRing), 81 * u, 0.5);
    XCTAssertEqualWithAccuracy(CGRectGetMidY(stickRing), bounds.size.height - 82 * u, 0.5);
    CGPoint faces = [self faceDiamondCenterInPad:pad];
    XCTAssertEqualWithAccuracy(faces.x, bounds.size.width - 81 * u, 0.5);
    XCTAssertEqualWithAccuracy(faces.y, bounds.size.height - 82 * u, 0.5);

    CGPoint stickCenter = CGPointMake(81 * u, bounds.size.height - 82 * u);
    CGPoint dpadCenter = CGPointMake(231 * u, bounds.size.height - 64 * u);
    CGPoint aCenter = [self faceAIn:layout bounds:bounds];
    CGPoint video = CGPointMake(CGRectGetMidX(layout.game), CGRectGetMidY(layout.game));
    DuoFakeTouch *stick = [self touchAt:stickCenter time:1];
    DuoFakeTouch *right = [self touchAt:CGPointMake(dpadCenter.x + 0.6 * 48 * u, dpadCenter.y) time:1];
    DuoFakeTouch *a = [self touchAt:aCenter time:1];
    DuoFakeTouch *game = [self touchAt:video time:1];
    [self beginTouches:@[stick, right, a, game] onPad:pad];
    [self moveTouch:stick to:CGPointMake(stickCenter.x + 30 * u, stickCenter.y) onPad:pad];
    DuoHarnessInput input = duo_harness_input();
    XCTAssertGreaterThan(input.lx, 0);
    XCTAssertEqual(input.buttons & (DM_BTN_RIGHT | DM_BTN_A), DM_BTN_RIGHT | DM_BTN_A);
    XCTAssertEqual(input.touch_count, 1);
    [self endTouches:@[stick, right, a, game] onPad:pad cancelled:NO];
    input = duo_harness_input();
    XCTAssertEqual(input.buttons, 0);
    XCTAssertEqual(input.touch_count, 0);
}

- (void)testTallerPictureFillsAScreenOfItsShape {
    // A sized vi::CreateLayer at 1920x1344 fills an unfolded iPhone Duo's matching landscape view
    CGFloat tall = 1920.0 / 1344.0;
    CGRect bounds = CGRectMake(0, 0, 1000, 700);
    DmLayout fit = dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, tall);
    XCTAssertTrue(CGRectEqualToRect(fit.game, bounds), @"Fit fills the screen with the picture of its shape: %@", NSStringFromCGRect(fit.game));
    XCTAssertEqualWithAccuracy(dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9).game.size.height, 562.5, 0.001, @"A 16:9 picture leaves bars");
    CGPoint top = dm_game_touch_point(fit.game, CGPointMake(500, 0));
    XCTAssertEqualWithAccuracy(top.y, 0, 0.0001, @"The view's top edge is the picture's top edge");
    CGPoint outside = dm_game_touch_point(fit.game, CGPointMake(-50, 900));
    XCTAssertEqualWithAccuracy(outside.x, 0, 0.0001);
    XCTAssertEqualWithAccuracy(outside.y, 0.999, 0.0001);
    CGRect phone = CGRectMake(0, 0, 844, 390);
    CGRect wide = dm_layout(phone, UIEdgeInsetsZero, NO, CGRectNull, tall).game;
    XCTAssertEqualWithAccuracy(wide.size.height, 390, 0.001, @"A wider screen fits the taller picture by its height");
    XCTAssertEqualWithAccuracy(wide.size.width / wide.size.height, tall, 0.01, @"Never stretched");
}

- (void)testCustomPictureKeepsAspectAndControlsAndBoundsItsTravel {
    CGRect bounds = CGRectMake(12, 20, 1133, 744);
    CGFloat aspect = 1920.0 / 1344.0;
    DmLayout fit = dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, aspect);
    DmLayout custom = dm_layout_custom_picture(fit, bounds, 0.2, -2, 2);
    XCTAssertTrue(custom.customPicture);
    XCTAssertTrue(CGRectEqualToRect(custom.controls, fit.controls));
    XCTAssertEqualWithAccuracy(custom.game.size.width, fit.game.size.width * 0.6, 0.001);
    XCTAssertEqualWithAccuracy(custom.game.size.width / custom.game.size.height, aspect, 0.001);
    XCTAssertEqualWithAccuracy(CGRectGetMinX(custom.game), CGRectGetMinX(bounds), 0.001);
    XCTAssertEqualWithAccuracy(CGRectGetMaxY(custom.game), CGRectGetMaxY(bounds), 0.001);
    DmLayout centered = dm_layout_custom_picture(fit, bounds, NAN, NAN, INFINITY);
    XCTAssertTrue(CGSizeEqualToSize(centered.game.size, fit.game.size));
    XCTAssertEqualWithAccuracy(CGRectGetMidX(centered.game), CGRectGetMidX(bounds), 0.001);
    XCTAssertEqualWithAccuracy(CGRectGetMidY(centered.game), CGRectGetMidY(bounds), 0.001);

    CGRect portrait = CGRectMake(0, 0, 390, 844);
    DmLayout split = dm_layout(portrait, UIEdgeInsetsZero, NO, CGRectNull, aspect);
    XCTAssertTrue(CGRectEqualToRect(dm_layout_custom_picture(split, portrait, 0.6, 1, 1).game, split.game));
    DmLayout tabletop = dm_layout(bounds, UIEdgeInsetsZero, YES, CGRectMake(12, 320, 1133, 24), aspect);
    XCTAssertTrue(tabletop.separated);
    XCTAssertTrue(CGRectEqualToRect(dm_layout_custom_picture(tabletop, bounds, 0.6, 1, 1).game, tabletop.game));
}

- (void)testCustomPictureTouchesFollowTheOffsetViewport {
    CGRect bounds = CGRectMake(0, 0, 1133, 744);
    DmLayout fit = dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);
    DmLayout custom = dm_layout_custom_picture(fit, bounds, 0.6, -0.25, 0.5);
    XCTAssertTrue(CGPointEqualToPoint([self faceAIn:custom bounds:bounds], [self faceAIn:fit bounds:bounds]));
    UIView *pad = [self padForLayout:custom bounds:bounds];
    CGRect rect = custom.game;
    DuoFakeTouch *bar = [self touchAt:CGPointMake(CGRectGetMidX(rect), CGRectGetMinY(rect) - 40) time:1];
    DuoFakeTouch *game = [self touchAt:CGPointMake(CGRectGetMinX(rect) + rect.size.width * 0.25, CGRectGetMidY(rect)) time:1];
    [self beginTouches:@[bar, game] onPad:pad];
    DuoHarnessInput input = duo_harness_input();
    XCTAssertEqual(input.touch_count, 1);
    XCTAssertEqualWithAccuracy(input.touches[0].x, 0.25, 0.001);
    XCTAssertEqualWithAccuracy(input.touches[0].y, 0.5, 0.001);
    [self endTouches:@[bar, game] onPad:pad cancelled:NO];
    XCTAssertEqual(duo_harness_input().touch_count, 0);
}

- (void)testProductionRootFollowsThePresentedPictureShape {
    UIViewController *root = [self harnessRootViewController];
    UIView *game = [root valueForKey:@"game"];
    front_picture_shape(1920, 1344);
    XCTestExpectation *applied = [self expectationWithDescription:@"shape applied"];
    dispatch_async(dispatch_get_main_queue(), ^{ [applied fulfill]; });
    [self waitForExpectations:@[applied] timeout:2];
    [root.view layoutIfNeeded];
    BOOL portrait = root.view.bounds.size.height > root.view.bounds.size.width;
    XCTAssertEqualWithAccuracy(game.frame.size.width / game.frame.size.height, 1920.0 / 1344.0, 0.01, @"The game's view takes the presented shape: %@", NSStringFromCGRect(game.frame));
    if (!portrait) XCTAssertEqualWithAccuracy(game.frame.size.height, root.view.bounds.size.height, 1.0);
    front_picture_shape(1920, 1080);   // back to 16:9 for the other tests
    XCTestExpectation *restored = [self expectationWithDescription:@"16:9 restored"];
    dispatch_async(dispatch_get_main_queue(), ^{ [restored fulfill]; });
    [self waitForExpectations:@[restored] timeout:2];
    [root.view layoutIfNeeded];
    XCTAssertEqualWithAccuracy(game.frame.size.width / game.frame.size.height, 16.0 / 9.0, 0.01);
}

- (void)testSmallSeparatedHitTargetsMeetMinimumsWithoutGrowingArtwork {
    CGRect bounds = CGRectMake(0, 0, 390, 844);
    DmLayout layout = [self separatedLayout:bounds];
    UIView *pad = [self padForLayout:layout bounds:bounds];
    CGFloat u = MIN(MIN(layout.controls.size.height / 430.0, layout.controls.size.width / 700.0), 1.3);
    XCTAssertEqualWithAccuracy(u, 390.0 / 700.0, 0.001);

    // Probe just inside 44 pt face targets, inward from each visible button center. The
    // expected button remains the nearest target even where neighboring target circles overlap.
    NSArray<NSString *> *faces = @[@"A", @"B", @"X", @"Y"];
    const uint64_t faceBits[] = {DM_BTN_A, DM_BTN_B, DM_BTN_X, DM_BTN_Y};
    const CGPoint faceOffsets[] = {{-21.5, 0}, {0, -21.5}, {0, 21.5}, {21.5, 0}};
    for (NSUInteger i = 0; i < faces.count; i++) {
        NSString *name = faces[i];
        CGPoint center = [self controlCenterNamed:name inPad:pad];
        CGPoint probe = CGPointMake(center.x + faceOffsets[i].x, center.y + faceOffsets[i].y);
        XCTAssertLessThan([self controlPathBoundsNamed:name inPad:pad].size.width, 44);
        XCTAssertFalse([self controlNamed:name containsPoint:probe inPad:pad], @"%@ artwork should keep its scaled visual size", name);
        [self assertButton:faceBits[i] at:probe onPad:pad time:10 + i];
    }

    // Shoulder buttons, triggers, and stick clicks are frequent 44 pt targets too.
    NSArray<NSString *> *wideButtons = @[@"ZL", @"L", @"ZR", @"R", @"L3", @"R3"];
    const uint64_t wideBits[] = {DM_BTN_ZL, DM_BTN_L, DM_BTN_ZR, DM_BTN_R, DM_BTN_LS, DM_BTN_RS};
    // Probe outward on corner controls that overlap expanded L3/R3 targets.
    const CGPoint wideOffsets[] = {{0, -21.5}, {0, 21.5}, {0, -21.5}, {0, 21.5}, {21.5, 0}, {-21.5, 0}};
    for (NSUInteger i = 0; i < wideButtons.count; i++) {
        NSString *name = wideButtons[i];
        CGPoint center = [self controlCenterNamed:name inPad:pad];
        CGPoint probe = CGPointMake(center.x + wideOffsets[i].x, center.y + wideOffsets[i].y);
        XCTAssertLessThan([self controlPathBoundsNamed:name inPad:pad].size.width, 44);
        XCTAssertFalse([self controlNamed:name containsPoint:probe inPad:pad], @"%@ artwork should keep its scaled visual size", name);
        [self assertButton:wideBits[i] at:probe onPad:pad time:20 + i];
    }

    // Minus/plus use 28 pt targets. Their vertical probe is outside the drawn pill.
    NSArray<NSString *> *menuButtons = @[@"−", @"+"];
    const uint64_t menuBits[] = {DM_BTN_MINUS, DM_BTN_PLUS};
    for (NSUInteger i = 0; i < menuButtons.count; i++) {
        NSString *name = menuButtons[i];
        CGPoint center = [self controlCenterNamed:name inPad:pad];
        CGPoint probe = CGPointMake(center.x, center.y + 13.25);
        XCTAssertLessThan([self controlPathBoundsNamed:name inPad:pad].size.height, 28);
        XCTAssertFalse([self controlNamed:name containsPoint:probe inPad:pad], @"%@ artwork should keep its scaled visual size", name);
        [self assertButton:menuBits[i] at:probe onPad:pad time:30 + i];
    }

    CAShapeLayer *menu = [self menuButtonInPad:pad];
    CGPoint menuCenter = [self menuCenterInPad:pad], menuProbe = CGPointMake(menuCenter.x, menuCenter.y + 21.5);
    XCTAssertLessThan(CGPathGetBoundingBox(menu.path).size.width, 28);
    XCTAssertFalse(CGPathContainsPoint(menu.path, NULL, menuProbe, false), @"The menu button's artwork keeps its scaled size");
    XCTAssertTrue([pad menuTakes:menuProbe], @"Its 44 pt target answers outside the drawn circle");
}

- (void)testExpandedTargetsRemainReachableWithinSafeAreaInNarrowSeparated {
    CGRect bounds = CGRectMake(0, 0, 390, 844);
    DmLayout layout = [self separatedLayout:bounds];
    // Model a 16 pt side safe area and 34 pt bottom safe area without depending on
    // the simulator's current display insets.
    layout.controls = CGRectMake(16, CGRectGetMinY(layout.controls), bounds.size.width - 32,
                                 CGRectGetHeight(layout.controls) - 34);
    UIView *pad = [self padForLayout:layout bounds:bounds];
    CGRect controls = layout.controls;

    for (NSString *name in @[@"A", @"B", @"X", @"Y"]) {
        CGPoint center = [self controlCenterNamed:name inPad:pad];
        XCTAssertGreaterThanOrEqual(center.x - 22, CGRectGetMinX(controls) - 0.01);
        XCTAssertLessThanOrEqual(center.x + 22, CGRectGetMaxX(controls) + 0.01);
        XCTAssertGreaterThanOrEqual(center.y - 22, CGRectGetMinY(controls) - 0.01);
        XCTAssertLessThanOrEqual(center.y + 22, CGRectGetMaxY(controls) + 0.01);
    }
    for (NSString *name in @[@"ZL", @"L", @"ZR", @"R", @"L3", @"R3"]) {
        CGPoint center = [self controlCenterNamed:name inPad:pad];
        XCTAssertGreaterThanOrEqual(center.x - 22, CGRectGetMinX(controls) - 0.01);
        XCTAssertLessThanOrEqual(center.x + 22, CGRectGetMaxX(controls) + 0.01);
        XCTAssertGreaterThanOrEqual(center.y - 22, CGRectGetMinY(controls) - 0.01);
        XCTAssertLessThanOrEqual(center.y + 22, CGRectGetMaxY(controls) + 0.01);
    }

    CGPoint a = [self controlCenterNamed:@"A" inPad:pad];
    CGPoint b = [self controlCenterNamed:@"B" inPad:pad];
    DuoFakeTouch *right = [self touchAt:CGPointMake(a.x + 21.5, a.y) time:1];
    [self beginTouches:@[right] onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_A);
    [self endTouches:@[right] onPad:pad cancelled:NO];
    DuoFakeTouch *bottom = [self touchAt:CGPointMake(b.x, b.y + 21.5) time:2];
    [self beginTouches:@[bottom] onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_B);
    [self endTouches:@[bottom] onPad:pad cancelled:NO];

    CGPoint zl = [self controlCenterNamed:@"ZL" inPad:pad];
    DuoFakeTouch *left = [self touchAt:CGPointMake(zl.x - 21.5, zl.y) time:3];
    [self beginTouches:@[left] onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_ZL);
    [self endTouches:@[left] onPad:pad cancelled:NO];

    XCTAssertTrue([pad menuTakes:CGPointMake([self menuCenterInPad:pad].x, CGRectGetMinY(controls) + 0.8)], @"The menu button stays reachable at the safe top edge");
}

- (void)testFaceTargetsKeepTheirMultiButtonSlideBehavior {
    CGRect bounds = CGRectMake(0, 0, 390, 844);
    DmLayout layout = [self separatedLayout:bounds];
    UIView *pad = [self padForLayout:layout bounds:bounds];
    CGPoint a = [self controlCenterNamed:@"A" inPad:pad];
    CGPoint b = [self controlCenterNamed:@"B" inPad:pad];
    DuoFakeTouch *touch = [self touchAt:a time:1];

    [self beginTouches:@[touch] onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_A);
    [self moveTouch:touch to:CGPointMake((a.x + b.x) / 2, (a.y + b.y) / 2) onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_A | DM_BTN_B,
                   @"A face touch near two enlarged targets should preserve the intentional union");
    [self moveTouch:touch to:b onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_B);
    [self endTouches:@[touch] onPad:pad cancelled:NO];
    XCTAssertEqual(duo_harness_input().buttons, 0);
}

- (void)testOverlappingLockedButtonTargetsChooseNearestAndStayLocked {
    CGRect bounds = CGRectMake(0, 0, 390, 844);
    UIView *pad = [self padForLayout:[self separatedLayout:bounds] bounds:bounds];
    CGPoint zl = [self controlCenterNamed:@"ZL" inPad:pad];
    CGPoint ls = [self controlCenterNamed:@"L3" inPad:pad];
    CGPoint nearerToL3 = CGPointMake(zl.x + (ls.x - zl.x) * 0.6, zl.y);
    DuoFakeTouch *touch = [self touchAt:nearerToL3 time:1];

    [self beginTouches:@[touch] onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_LS,
                   @"When enlarged shoulder/click targets overlap, the nearest normalized target wins");
    [self moveTouch:touch to:zl onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_LS,
                   @"A regular button stays owned by the touch-down selection while the finger moves");
    [self endTouches:@[touch] onPad:pad cancelled:NO];
    XCTAssertEqual(duo_harness_input().buttons, 0);
}

- (void)testMenuButtonAndMinusOverlapUseNearestTargetThenKeepOwnership {
    CGRect bounds = CGRectMake(0, 0, 390, 844);
    UIView *pad = [self padForLayout:[self separatedLayout:bounds] bounds:bounds];
    CGPoint minus = [self controlCenterNamed:@"−" inPad:pad];
    CGPoint m = [self menuCenterInPad:pad];
    XCTAssertFalse([pad menuTakes:minus], @"− keeps its own centre");
    XCTAssertTrue([pad menuTakes:m]);
    BOOL last = NO; int flips = 0;
    for (int i = 0; i <= 40; i++) {   // from − to the menu button: the nearer normalized target wins, so the owner changes once
        CGPoint p = CGPointMake(minus.x + (m.x - minus.x) * i / 40.0, minus.y + (m.y - minus.y) * i / 40.0);
        BOOL takes = [pad menuTakes:p];
        if (takes != last) { flips++; last = takes; }
    }
    XCTAssertEqual(flips, 1);
    DuoFakeTouch *minusTouch = [self touchAt:minus time:1];
    [self beginTouches:@[minusTouch] onPad:pad];
    [self moveTouch:minusTouch to:m onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_MINUS, @"A − touch slid onto the menu button stays −");
    [self endTouches:@[minusTouch] onPad:pad cancelled:NO];
    XCTAssertEqual(duo_harness_input().buttons, 0);
}

- (void)testMenuButtonModesDimFadeAndOff {
    const char *mode = getenv("DM_MENU_BUTTON");
    NSString *savedMode = mode ? [NSString stringWithUTF8String:mode] : nil;
    [self addTeardownBlock:^{
        dm_gamepad_menu_open(0);
        if (savedMode) setenv("DM_MENU_BUTTON", savedMode.UTF8String, 1);
        else unsetenv("DM_MENU_BUTTON");
    }];
    unsetenv("DM_MENU_BUTTON");
    CGRect bounds = CGRectMake(0, 0, 844, 390);
    DmLayout layout = dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);

    // Dimmed (default): dims to 25%, still takes its touches, brightens when touched or while the menu is up, ignores the other controls' touches.
    UIView *pad = [self padForLayout:layout bounds:bounds];
    CAShapeLayer *menu = [self menuButtonInPad:pad];
    CGPoint center = [self menuCenterInPad:pad];
    XCTAssertFalse(menu.hidden);
    XCTAssertEqual(menu.opacity, 1);
    [pad fadeMenu];
    XCTAssertEqual(menu.opacity, 0.25f);
    XCTAssertTrue([pad menuTakes:center], @"The dimmed menu button still takes its touches");
    DuoFakeTouch *touch = [self touchAt:[self controlCenterNamed:@"A" inPad:pad] time:1];
    [self beginTouches:@[touch] onPad:pad];
    [self endTouches:@[touch] onPad:pad cancelled:NO];
    XCTAssertEqual(menu.opacity, 0.25f, @"A touch on another control leaves the menu button dimmed");
    DuoFakeTouch *onMenu = [self touchAt:center time:2];   // cancelled, so the menu itself does not open
    [self beginTouches:@[onMenu] onPad:pad];
    XCTAssertEqual(menu.opacity, 1);
    XCTAssertEqual(duo_harness_input().touch_count, 0, @"The menu button's touch does not reach the game");
    [self endTouches:@[onMenu] onPad:pad cancelled:YES];
    [pad fadeMenu];
    dm_gamepad_menu_open(1);
    [self flushMainQueue];
    XCTAssertEqual(menu.opacity, 1, @"Opening the menu brings the button back");
    [pad fadeMenu];
    XCTAssertEqual(menu.opacity, 1, @"The menu button stays visible while its menu is open");
    dm_gamepad_menu_open(0);
    [pad fadeMenu];
    XCTAssertEqual(menu.opacity, 0.25f);

    // Auto-hide (fade): hides, and any touch brings it back; that touch goes to the game instead of opening the menu.
    setenv("DM_MENU_BUTTON", "fade", 1);
    UIView *fadePad = [self padForLayout:layout bounds:bounds];
    CAShapeLayer *fadeMenu = [self menuButtonInPad:fadePad];
    XCTAssertFalse(fadeMenu.hidden);
    XCTAssertEqual(fadeMenu.opacity, 1);
    [fadePad fadeMenu];
    XCTAssertEqual(fadeMenu.opacity, 0);
    DuoFakeTouchEvent *revealEvent = [DuoFakeTouchEvent new];
    revealEvent.fakeTime = 42.5;
    XCTAssertEqual([fadePad hitTest:center withEvent:revealEvent], fadePad);
    XCTAssertEqual(fadeMenu.opacity, 1, @"A touch brings an auto-hidden menu button back");
    [fadePad hitTest:center withEvent:revealEvent];   // UIKit may hit-test one event twice
    DuoFakeTouch *reveal = [self touchAt:center time:42.5];
    [self beginTouches:@[reveal] onPad:fadePad event:revealEvent];
    XCTAssertEqual(duo_harness_input().touch_count, 1, @"The revealing touch goes to the game, not to the menu button");
    [self endTouches:@[reveal] onPad:fadePad cancelled:NO];
    DuoFakeTouchEvent *nextEvent = [DuoFakeTouchEvent new];
    nextEvent.fakeTime = 43.0;
    [fadePad hitTest:center withEvent:nextEvent];
    DuoFakeTouch *next = [self touchAt:center time:43.0];
    [self beginTouches:@[next] onPad:fadePad event:nextEvent];
    XCTAssertEqual(duo_harness_input().touch_count, 0, @"The next touch is the menu button's");
    [self endTouches:@[next] onPad:fadePad cancelled:YES];
    [fadePad fadeMenu];
    XCTAssertEqual(fadeMenu.opacity, 0);

    // Off: not drawn, and its place goes to the game.
    setenv("DM_MENU_BUTTON", "off", 1);
    UIView *offPad = [self padForLayout:layout bounds:bounds];
    CAShapeLayer *offMenu = [self menuButtonInPad:offPad];
    XCTAssertTrue(offMenu.hidden);
    XCTAssertFalse([offPad menuTakes:center]);
    DuoFakeTouch *offTouch = [self touchAt:center time:3];
    [self beginTouches:@[offTouch] onPad:offPad];
    XCTAssertEqual(duo_harness_input().touch_count, 1);
    [self endTouches:@[offTouch] onPad:offPad cancelled:NO];
    XCTAssertTrue(offMenu.hidden, @"Off stays hidden after a touch");
}

static int g_duo_editor_closed;
static void duo_editor_closed(void) { g_duo_editor_closed++; }

- (void)dragFrom:(CGPoint)from by:(CGPoint)delta onPad:(UIView *)pad {
    DuoFakeTouch *finger = [self touchAt:from time:1];
    [self beginTouches:@[finger] onPad:pad];
    [self moveTouch:finger to:CGPointMake(from.x + delta.x, from.y + delta.y) onPad:pad];
    [self endTouches:@[finger] onPad:pad cancelled:NO];
    [pad layoutIfNeeded];
}

- (void)testLayoutEditorMovesGroupsKeepsThemOnScreenAndSaves {
    [self addTeardownBlock:^{ dm_pad_reset_layout(); }];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    CGRect bounds = CGRectMake(0, 0, 844, 390);
    DmLayout layout = dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);
    UIView *pad = [self padForLayout:layout bounds:bounds];
    CGPoint menu = [self menuCenterInPad:pad], a = [self controlCenterNamed:@"A" inPad:pad], b = [self controlCenterNamed:@"B" inPad:pad];
    CGPoint faces = [self faceDiamondCenterInPad:pad], zl = [self controlCenterNamed:@"ZL" inPad:pad];
    [pad fadeMenu];

    // Opening releases what is held; a finger then moves a whole group, nothing reaches the game, and the menu button is at full opacity.
    DuoFakeTouch *held = [self touchAt:a time:1];
    [self beginTouches:@[held] onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_A);
    g_duo_editor_closed = 0;
    dm_pad_edit_begin(duo_editor_closed);
    XCTAssertEqual(duo_harness_input().buttons, 0u, @"Opening the editor releases held controls");
    XCTAssertEqual([self menuButtonInPad:pad].opacity, 1);
    [self dragFrom:menu by:CGPointMake(100, 110) onPad:pad];
    XCTAssertEqualWithAccuracy([self menuCenterInPad:pad].x, menu.x + 100, 0.01);
    XCTAssertEqualWithAccuracy([self menuCenterInPad:pad].y, menu.y + 110, 0.01);
    DuoFakeTouch *finger = [self touchAt:faces time:2];
    [self beginTouches:@[finger] onPad:pad];
    [self moveTouch:finger to:CGPointMake(faces.x - 60, faces.y - 40) onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, 0u);
    XCTAssertEqual(duo_harness_input().touch_count, 0, @"Nothing the editor's finger does reaches the game");
    [self endTouches:@[finger] onPad:pad cancelled:NO];
    [pad layoutIfNeeded];
    CGPoint a1 = [self controlCenterNamed:@"A" inPad:pad], b1 = [self controlCenterNamed:@"B" inPad:pad];
    XCTAssertEqualWithAccuracy(a1.x, a.x - 60, 0.01); XCTAssertEqualWithAccuracy(a1.y, a.y - 40, 0.01);
    XCTAssertEqualWithAccuracy(b1.x, b.x - 60, 0.01, @"The diamond moves as one group"); XCTAssertEqualWithAccuracy(b1.y, b.y - 40, 0.01);
    XCTAssertTrue(DuoPointsMatch([self controlCenterNamed:@"ZL" inPad:pad], zl), @"The other groups stay where they are");
    XCTAssertNil([defaults objectForKey:@"DmPadOffsets"], @"Not saved before Done");

    // Done saves and hands back; the moved controls answer at their new place, and the next pad starts with them.
    [pad editEnd];
    XCTAssertEqual(g_duo_editor_closed, 1);
    XCTAssertNotNil([defaults objectForKey:@"DmPadOffsets"]);
    [self assertButton:DM_BTN_A at:a1 onPad:pad time:3];
    XCTAssertTrue([pad menuTakes:[self menuCenterInPad:pad]]);
    XCTAssertFalse([pad menuTakes:menu]);
    UIView *reopened = [self padForLayout:layout bounds:bounds];
    XCTAssertTrue(DuoPointsMatch([self controlCenterNamed:@"A" inPad:reopened], a1));
    XCTAssertEqualWithAccuracy([self menuCenterInPad:reopened].x, menu.x + 100, 0.01);

    // Cancel puts back the places the editor opened with; a group dragged past an edge stays 28 points inside.
    dm_pad_edit_begin(duo_editor_closed);
    [self dragFrom:[self faceDiamondCenterInPad:reopened] by:CGPointMake(-2000, -2000) onPad:reopened];
    XCTAssertTrue(DuoPointsMatch([self faceDiamondCenterInPad:reopened], CGPointMake(28, 28)));
    [reopened editCancel];
    [reopened layoutIfNeeded];
    XCTAssertEqual(g_duo_editor_closed, 2);
    XCTAssertTrue(DuoPointsMatch([self controlCenterNamed:@"A" inPad:reopened], a1));

    // A control the menu hides cannot be moved; Reset puts every group home.
    dm_pad_set_control_shown(0, 0); dm_pad_set_control_shown(1, 0);
    [reopened layoutIfNeeded];
    CGRect ring = [self largestShapePathBoundsInLayer:reopened.layer];
    dm_pad_edit_begin(duo_editor_closed);
    [self dragFrom:CGPointMake(CGRectGetMidX(ring), CGRectGetMidY(ring)) by:CGPointMake(80, -80) onPad:reopened];
    XCTAssertTrue(DuoRectsMatch([self largestShapePathBoundsInLayer:reopened.layer], ring), @"The hidden stick stays where it is");
    [reopened resetOffsets];
    [reopened layoutIfNeeded];
    [reopened editEnd];
    XCTAssertTrue(DuoPointsMatch([self controlCenterNamed:@"A" inPad:reopened], a));
    XCTAssertTrue(DuoPointsMatch([self menuCenterInPad:reopened], menu));

    // Malformed saved positions are ignored.
    NSMutableArray *wild = [NSMutableArray array];
    for (int i = 0; i < 20; i++) [wild addObject:i % 3 == 0 ? @(NAN) : i % 3 == 1 ? @1e9 : (id)@[]];
    for (id bad in @[@[@1, @2], wild, @"garbage"]) {
        [defaults setObject:bad forKey:@"DmPadOffsets"];
        UIView *sanitized = [self padForLayout:layout bounds:bounds];
        XCTAssertTrue(DuoPointsMatch([self controlCenterNamed:@"A" inPad:sanitized], a), @"Malformed positions %@ start at the defaults", bad);
        XCTAssertTrue(DuoPointsMatch([self menuCenterInPad:sanitized], menu));
    }
}

- (void)testControlsKeepTheirPlacesAfterTurningThereAndBack {
    [self addTeardownBlock:^{ dm_pad_reset_layout(); }];
    CGRect wide = CGRectMake(0, 0, 844, 390), tall = CGRectMake(0, 0, 390, 844);
    DmLayout landscape = dm_layout(wide, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);
    DmLayout portrait = dm_layout(tall, UIEdgeInsetsMake(59, 0, 34, 0), NO, CGRectNull, DM_PICTURE_16_9);
    UIView *pad = [self padForLayout:landscape bounds:wide];
    dm_pad_edit_begin(NULL);
    CGRect ring = [self largestShapePathBoundsInLayer:pad.layer];
    [self dragFrom:CGPointMake(CGRectGetMidX(ring), CGRectGetMidY(ring)) by:CGPointMake(650, -200) onPad:pad];   // past the upright screen's edge
    [pad editEnd];
    ring = [self largestShapePathBoundsInLayer:pad.layer];
    NSArray<NSString *> *names = @[@"A", @"B", @"X", @"Y", @"L", @"R", @"ZL", @"ZR", @"+", @"−", @"L3", @"R3"];
    NSMutableDictionary<NSString *, NSValue *> *before = [NSMutableDictionary dictionary];
    for (NSString *n in names) before[n] = [NSValue valueWithCGPoint:[self controlCenterNamed:n inPad:pad]];
    CGPoint menu = [self menuCenterInPad:pad];
    pad.frame = tall; dm_gamepad_arrange(pad, portrait); [pad setNeedsLayout]; [pad layoutIfNeeded];
    XCTAssertEqualWithAccuracy(CGRectGetMidX([self largestShapePathBoundsInLayer:pad.layer]), 390 - 28, 0.01, @"Upright, the stick is kept on the screen");
    pad.frame = wide; dm_gamepad_arrange(pad, landscape); [pad setNeedsLayout]; [pad layoutIfNeeded];
    for (NSString *n in names) {
        CGPoint now = [self controlCenterNamed:n inPad:pad], was = before[n].CGPointValue;
        XCTAssertTrue(DuoPointsMatch(now, was), @"%@ was at %@ and is at %@ after turning there and back", n, NSStringFromCGPoint(was), NSStringFromCGPoint(now));
    }
    XCTAssertTrue(DuoRectsMatch([self largestShapePathBoundsInLayer:pad.layer], ring), @"The moved stick is back where the player put it");
    XCTAssertTrue(DuoPointsMatch([self menuCenterInPad:pad], menu));
}

- (void)testMenuButtonTakesItsWholeTargetWhileTheControlsAreHidden {
    [self addTeardownBlock:^{ dm_pad_reset_layout(); }];
    CGRect bounds = CGRectMake(0, 0, 844, 390);
    UIView *pad = [self padForLayout:dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9) bounds:bounds];
    CALayer *controls = [self textLayerNamed:@"A" inLayer:pad.layer].superlayer.superlayer;
    CGPoint menu = [self menuCenterInPad:pad], beside = CGPointMake(menu.x - 21, menu.y);   // inside the menu button's circle, nearer to −
    XCTAssertFalse([pad menuTakes:beside]);
    [self assertButton:DM_BTN_MINUS at:beside onPad:pad time:1];

    GCController *controller = [GCController controllerWithExtendedGamepad];
    [self setHarnessControllers:@[controller] notification:GCControllerDidConnectNotification];
    [self flushMainQueue];
    XCTAssertTrue(controls.hidden);
    XCTAssertEqual(dm_pad_controller_in_use(), 1);
    XCTAssertFalse([self menuButtonInPad:pad].hidden, @"The menu button stays with a controller");
    XCTAssertTrue([pad menuTakes:beside], @"A hidden − takes nothing from the menu button");
    [self setHarnessControllers:@[] notification:GCControllerDidDisconnectNotification];
    [self flushMainQueue];
    XCTAssertFalse(controls.hidden);
    XCTAssertEqual(dm_pad_controller_in_use(), 0);
    XCTAssertFalse([pad menuTakes:beside]);

    // Hidden by the player: only the menu button is drawn, and every other touch goes to the game.
    CGPoint a = [self controlCenterNamed:@"A" inPad:pad];
    dm_pad_set_visible(0);
    XCTAssertFalse(dm_pad_visible());
    XCTAssertTrue(controls.hidden);
    XCTAssertTrue([pad menuTakes:beside]);
    DuoFakeTouch *touch = [self touchAt:a time:2];
    [self beginTouches:@[touch] onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, 0u);
    XCTAssertEqual(duo_harness_input().touch_count, 1);
    [self endTouches:@[touch] onPad:pad cancelled:NO];
    UIView *reopened = [self padForLayout:dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9) bounds:bounds];
    XCTAssertTrue([self textLayerNamed:@"A" inLayer:reopened.layer].superlayer.superlayer.hidden, @"and stays so at the next start");
    dm_pad_set_visible(1);
    XCTAssertFalse([self textLayerNamed:@"A" inLayer:reopened.layer].superlayer.superlayer.hidden);
}

- (void)testTapLayoutReleasesHeldKeysAndIsSaved {
    dm_set_opmode(0);
    CGRect bounds = CGRectMake(0, 0, 844, 390);
    DmLayout layout = dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);
    UIView *pad = [self padForLayout:layout bounds:bounds];
    XCTAssertEqual(dm_pad_layout(), 1);
    XCTAssertFalse([self textLayerNamed:@"L3" inLayer:pad.layer].superlayer.hidden, @"The 3D layout shows L3");
    CGPoint aCenter = [self faceAIn:layout bounds:bounds];
    DuoFakeTouch *a = [self touchAt:aCenter time:1];
    [self beginTouches:@[a] onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_A);
    dm_pad_set_layout(2);
    XCTAssertEqual(duo_harness_input().buttons, 0, @"Switching to Tap releases every held key");
    XCTAssertEqual(dm_pad_layout(), 2);
    XCTAssertEqualObjects([NSUserDefaults.standardUserDefaults objectForKey:@"DmPadLayout"], @2, @"and is kept for the next start");
    XCTAssertTrue([self textLayerNamed:@"A" inLayer:pad.layer].superlayer.hidden);
    XCTAssertFalse([self menuButtonInPad:pad].hidden);
    XCTAssertTrue([pad menuTakes:[self menuCenterInPad:pad]], @"Tap keeps the menu button, so the menu is still reachable");
    DuoFakeTouch *tap = [self touchAt:aCenter time:2];
    [self beginTouches:@[tap] onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, 0u);
    XCTAssertEqual(duo_harness_input().touch_count, 1, @"Tap sends every other touch to the game");
    [self endTouches:@[tap] onPad:pad cancelled:NO];
    dm_pad_set_layout(0);
    XCTAssertEqual(dm_pad_layout(), 0);
    XCTAssertFalse([self textLayerNamed:@"A" inLayer:pad.layer].superlayer.hidden);
    XCTAssertTrue([self textLayerNamed:@"L3" inLayer:pad.layer].superlayer.hidden, @"L3 and R3 belong to the 3D layout");
    dm_pad_set_layout(1);
    XCTAssertEqualObjects([NSUserDefaults.standardUserDefaults objectForKey:@"DmPadLayout"], @1);
    [self endTouches:@[a] onPad:pad cancelled:YES];
}

- (void)testDockingDropsTheTapLayout {
    [self addTeardownBlock:^{ dm_set_opmode(0); }];
    dm_set_opmode(0);
    CGRect bounds = CGRectMake(0, 0, 844, 390);
    DmLayout layout = dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);
    UIView *pad = [self padForLayout:layout bounds:bounds];
    XCTAssertTrue(dm_pad_tap_allowed());
    dm_pad_set_layout(2);
    XCTAssertEqual(dm_pad_layout(), 2);
    dm_set_opmode(1); dm_gamepad_opmode_changed();
    XCTAssertEqual(dm_pad_layout(), 0, @"Docked, the game reads no touch screen: Tap goes");
    XCTAssertFalse([self textLayerNamed:@"A" inLayer:pad.layer].superlayer.hidden);
    XCTAssertEqualObjects([NSUserDefaults.standardUserDefaults objectForKey:@"DmPadLayout"], @2, @"unsaved, so a start in handheld mode brings Tap back");
    XCTAssertFalse(dm_pad_tap_allowed());
    XCTAssertTrue(dm_pad_layout_offered(0) && dm_pad_layout_offered(1));
    XCTAssertFalse(dm_pad_layout_offered(2));
    UIView *docked = [self padForLayout:layout bounds:bounds];
    XCTAssertEqual(dm_pad_layout(), 0, @"A docked start with Tap saved shows the 2D controls");
    dm_pad_set_layout(2);
    XCTAssertEqual(dm_pad_layout(), 0, @"Tap cannot be picked while docked");
    XCTAssertFalse([self textLayerNamed:@"A" inLayer:docked.layer].superlayer.hidden);
}

- (void)testInGameMenuSettingsTakeEffectAtOnce {
    UIViewController *root = [self harnessRootViewController];
    XCTAssertNotNil(root);
    [root.view layoutIfNeeded];
    XCTAssertTrue(dm_setting_live("DM_OPMODE", NULL) && dm_setting_live("DM_RUMBLE", NULL)
                  && dm_setting_live("DM_AUDIO_MUTE", NULL)
                  && dm_setting_live("DM_SHOW_FPS", NULL) && dm_setting_live("DM_TOUCH_HAPTICS", NULL)
                  && dm_setting_live("DM_VIEWPORT_CUSTOM", NULL) && dm_setting_live("DM_VIEWPORT_SCALE", NULL)
                  && dm_setting_live("DM_VIEWPORT_X", NULL) && dm_setting_live("DM_VIEWPORT_Y", NULL));
    XCTAssertFalse(dm_setting_live("DM_MENU_BUTTON", NULL), @"The button opens the menu, so the menu cannot offer to hide it");
    XCTAssertFalse(dm_setting_live("DM_LANG", NULL), @"A setting the game reads once at start is not offered");
    XCTAssertFalse(dm_setting_live("DM_FPS_TARGET", NULL));

    UIView *game = [root valueForKey:@"game"];
    UIView *pad = [root valueForKey:@"pad"];
    NSPredicate *touchControlsActive = [NSPredicate predicateWithFormat:@"padOff == NO"];
    XCTNSPredicateExpectation *ready = [[XCTNSPredicateExpectation alloc] initWithPredicate:touchControlsActive object:pad];
    XCTAssertEqual([XCTWaiter waitForExpectations:@[ready] timeout:5.0], XCTWaiterResultCompleted);
    CGRect originalFrame = root.view.frame;
    UIViewAutoresizing originalMask = root.view.autoresizingMask;
    root.view.autoresizingMask = UIViewAutoresizingNone;
    @try {
        CGRect landscape = CGRectMake(0, 0, 1133, 744);
        root.view.frame = landscape;
        [root.view setNeedsLayout]; [root.view layoutIfNeeded];
        DmLayout fit = dm_layout(landscape, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);
        XCTAssertTrue(DuoRectsMatch(game.frame, fit.game));

        dm_setting_live("DM_VIEWPORT_CUSTOM", "1");
        dm_setting_live("DM_VIEWPORT_SCALE", "0.60");
        dm_setting_live("DM_VIEWPORT_X", "1.00");
        dm_setting_live("DM_VIEWPORT_Y", "-1.00");
        [root.view layoutIfNeeded];
        DmLayout custom = dm_layout_custom_picture(fit, landscape, 0.6, 1, -1);
        XCTAssertTrue(DuoRectsMatch(game.frame, custom.game));

        // Verify touch mapping updates to the live-adjusted viewport and ignores the surrounding margin.
        [pad setValue:@YES forKey:@"tap"];
        DuoFakeTouch *margin = [self touchAt:CGPointMake(CGRectGetMinX(custom.game) - 40, CGRectGetMidY(custom.game)) time:1];
        DuoFakeTouch *inside = [self touchAt:CGPointMake(CGRectGetMinX(custom.game) + custom.game.size.width * 0.25, CGRectGetMidY(custom.game)) time:1];
        [self beginTouches:@[margin, inside] onPad:pad];
        DuoHarnessInput input = duo_harness_input();
        XCTAssertEqual(input.touch_count, 1);
        XCTAssertEqualWithAccuracy(input.touches[0].x, 0.25, 0.001);
        XCTAssertEqualWithAccuracy(input.touches[0].y, 0.5, 0.001);

        // Adjusting position mid-game releases held touches and remaps subsequent touches to the new rect.
        dm_setting_live("DM_VIEWPORT_X", "-1.00");
        [root.view layoutIfNeeded];
        DmLayout moved = dm_layout_custom_picture(fit, landscape, 0.6, -1, -1);
        XCTAssertTrue(DuoRectsMatch(game.frame, moved.game));
        XCTAssertEqual(duo_harness_input().touch_count, 0, @"Live viewport changes release active touches");
        DuoFakeTouch *after = [self touchAt:CGPointMake(CGRectGetMinX(moved.game) + moved.game.size.width * 0.75, CGRectGetMidY(moved.game)) time:2];
        [self beginTouches:@[after] onPad:pad];
        input = duo_harness_input();
        XCTAssertEqual(input.touch_count, 1);
        XCTAssertEqualWithAccuracy(input.touches[0].x, 0.75, 0.001);
        XCTAssertEqualWithAccuracy(input.touches[0].y, 0.5, 0.001);
        [self endTouches:@[after] onPad:pad cancelled:NO];
        [pad setValue:@NO forKey:@"tap"];
    } @finally {
        dm_setting_live("DM_VIEWPORT_CUSTOM", "0");
        dm_setting_live("DM_VIEWPORT_SCALE", "1.00");
        dm_setting_live("DM_VIEWPORT_X", "0");
        dm_setting_live("DM_VIEWPORT_Y", "0");
        root.view.frame = originalFrame;
        root.view.autoresizingMask = originalMask;
        [root.view setNeedsLayout];
        [root.view layoutIfNeeded];
    }

    dm_setting_live("DM_RUMBLE", "0"); XCTAssertEqual(duo_harness_rumble(), 0);
    dm_setting_live("DM_RUMBLE", "1"); XCTAssertEqual(duo_harness_rumble(), 1);
    dm_setting_live("DM_AUDIO_MUTE", "1"); XCTAssertEqual(dm_audio_muted(), 1);
    dm_setting_live("DM_AUDIO_MUTE", "0"); XCTAssertEqual(dm_audio_muted(), 0);
    dm_setting_live("DM_OPMODE", "1"); XCTAssertEqual(dm_opmode(), 1);
    dm_setting_live("DM_OPMODE", "0"); XCTAssertEqual(dm_opmode(), 0);
    dm_setting_live("DM_SHOW_FPS", "1");
    UILabel *fps = [root valueForKey:@"fps"];
    XCTAssertNotNil(fps); XCTAssertFalse(fps.hidden);
    dm_setting_live("DM_SHOW_FPS", "0"); XCTAssertTrue(fps.hidden);
}

- (void)testGameViewDrawableHonoursAPixelCap {
    UIViewController *root = [self harnessRootViewController];
    [root.view layoutIfNeeded];
    UIView *game = [root valueForKey:@"game"];
    CAMetalLayer *metal = (CAMetalLayer *)game.layer;
    CGFloat full = metal.drawableSize.width;
    XCTAssertGreaterThan(full, 300);
    [game setValue:@300 forKey:@"maxPixelWidth"]; [game setNeedsLayout]; [game layoutIfNeeded];
    XCTAssertEqualWithAccuracy(metal.drawableSize.width, 300, 1, @"A TV's cap survives every later layout pass (DmGameView layoutSubviews)");
    [game setNeedsLayout]; [game layoutIfNeeded];
    XCTAssertEqualWithAccuracy(metal.drawableSize.width, 300, 1);
    [game setValue:@0 forKey:@"maxPixelWidth"]; [game setNeedsLayout]; [game layoutIfNeeded];
    XCTAssertEqualWithAccuracy(metal.drawableSize.width, full, 1);
}

- (void)testGamepadTextLayersRefreshScaleFromTheCurrentTraitCollection {
    if (@available(iOS 17.0, *)) {
        CGRect bounds = CGRectMake(0, 0, 844, 390);
        DmLayout layout = dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);
        UIView *pad = [self padForLayout:layout bounds:bounds];
        CATextLayer *face = [self textLayerNamed:@"A" inLayer:pad.layer];
        XCTAssertNotNil(face);
        UIViewController *root = nil;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) if (window.isKeyWindow) root = window.rootViewController;
        }
        XCTAssertNotNil(root);
        pad.frame = root.view.bounds;
        [root.view addSubview:pad];
        [root.view layoutIfNeeded];
        [pad layoutIfNeeded];
        CGRect visualBefore = [self controlPathBoundsNamed:@"A" inPad:pad];
        CGFloat currentScale = pad.traitCollection.displayScale;
        CGFloat overrideScale = fabs(currentScale - 1.0) < 0.01 ? 2.0 : 1.0;

        pad.traitOverrides.displayScale = overrideScale;
        [pad setNeedsLayout];
        [pad layoutIfNeeded];

        XCTAssertEqualWithAccuracy(pad.traitCollection.displayScale, overrideScale, 0.001);
        XCTAssertEqualWithAccuracy(face.contentsScale, overrideScale, 0.001);
        XCTAssertEqualWithAccuracy([self controlPathBoundsNamed:@"A" inPad:pad].size.width, visualBefore.size.width, 0.001,
                                   @"Changing the text raster scale must not resize the gamepad artwork");
        pad.traitOverrides.displayScale = currentScale;
        [pad removeFromSuperview];
    }
}

- (void)testFrontRootStartsProductionGamepadAndMatchesCurrentGeometry {
    UIViewController *root = [self harnessRootViewController];
    XCTAssertNotNil(root);
    [root.view layoutIfNeeded];
    UIView *game = [root valueForKey:@"game"];
    UIView *pad = [root valueForKey:@"pad"];
    XCTAssertNotNil(game);
    XCTAssertNotNil(pad);
    CGRect division = CGRectNull;
#if DUO_HARNESS_HAS_NATIVE_POSE_API
    if (@available(iOS 27.1, *)) {
        for (UIViewReservedRegion *region in [root.view reservedRegionsOfKind:UIViewReservedRegionKind.divisionRegionKind options:UIViewReservedRegionQueryOptionsIncludeInactive]) {
            CGRect candidate = dm_horizontal_division(root.view.bounds, region.frame);
            if (CGRectIsNull(division) && !CGRectIsNull(candidate)) division = candidate;
        }
    }
#endif
    BOOL partiallyOpen = [[root valueForKey:@"partiallyOpen"] boolValue];
    BOOL duo = [[root valueForKey:@"hingeStatus"] integerValue] != 0 || !CGRectIsNull(division);
    UIEdgeInsets insets = dm_game_safe_insets(root.view.bounds, root.view.safeAreaInsets, duo);
    DmLayout layout = dm_layout(root.view.bounds, insets, partiallyOpen, division, DM_PICTURE_16_9);
    XCTAssertTrue(DuoRectsMatch(game.frame, layout.game),
                  @"The production game view must use the current scene bounds and native division region: actual %@, expected %@",
                  NSStringFromCGRect(game.frame), NSStringFromCGRect(layout.game));
    XCTAssertTrue(CGRectEqualToRect(pad.frame, root.view.bounds));
    XCTAssertTrue([game.layer isKindOfClass:CAMetalLayer.class]);
    CAMetalLayer *metal = (CAMetalLayer *)game.layer;
    UIScreen *screen = root.view.window.windowScene.screen;
    XCTAssertNotNil(screen);
    XCTAssertEqualWithAccuracy(metal.drawableSize.width, game.bounds.size.width * screen.nativeScale, 1.0);
    XCTAssertEqualWithAccuracy(metal.drawableSize.height, game.bounds.size.height * screen.nativeScale, 1.0);
}

- (void)testProductionRootRelayoutsMetalAndInputDuringWindowResizing {
    UIViewController *root = [self harnessRootViewController];
    UIView *game = [root valueForKey:@"game"];
    UIView *pad = [root valueForKey:@"pad"];
    NSPredicate *touchControlsActive = [NSPredicate predicateWithFormat:@"padOff == NO"];
    XCTNSPredicateExpectation *ready = [[XCTNSPredicateExpectation alloc] initWithPredicate:touchControlsActive object:pad];
    XCTAssertEqual([XCTWaiter waitForExpectations:@[ready] timeout:5.0], XCTWaiterResultCompleted);
    CGRect original = root.view.frame;
    UIViewAutoresizing originalMask = root.view.autoresizingMask;
    root.view.autoresizingMask = UIViewAutoresizingNone;
    const CGSize sizes[] = {{1024, 768}, {744, 900}, {375, 650}, {640, 360}, {500, 500}, {1024, 768}};
    @try {
        for (NSUInteger i = 0; i < sizeof sizes / sizeof sizes[0]; i++) {
            root.view.frame = (CGRect){CGPointZero, sizes[i]};
            [root.view setNeedsLayout];
            [root.view layoutIfNeeded];
            XCTAssertTrue(CGSizeEqualToSize(root.view.bounds.size, sizes[i]));
            XCTAssertTrue(CGRectEqualToRect(pad.frame, root.view.bounds));
            XCTAssertTrue(CGRectContainsRect(root.view.bounds, game.frame));
            XCTAssertEqualWithAccuracy(game.bounds.size.width / game.bounds.size.height, 16.0 / 9.0, 0.001);
            CAMetalLayer *metal = (CAMetalLayer *)game.layer;
            CGFloat scale = root.view.window.windowScene.screen.nativeScale;
            XCTAssertEqualWithAccuracy(metal.drawableSize.width, game.bounds.size.width * scale, 1.0);
            XCTAssertEqualWithAccuracy(metal.drawableSize.height, game.bounds.size.height * scale, 1.0);
            [self assertButton:DM_BTN_A at:[self controlCenterNamed:@"A" inPad:pad] onPad:pad time:i + 1];
            [pad setValue:@YES forKey:@"tap"];
            DuoFakeTouch *touch = [self touchAt:CGPointMake(CGRectGetMidX(game.frame), CGRectGetMidY(game.frame)) time:i + 1];
            [self beginTouches:@[touch] onPad:pad];
            XCTAssertEqual(duo_harness_input().touch_count, 1);
            XCTAssertEqualWithAccuracy(duo_harness_input().touches[0].x, 0.5, 0.001);
            XCTAssertEqualWithAccuracy(duo_harness_input().touches[0].y, 0.5, 0.001);
            [self endTouches:@[touch] onPad:pad cancelled:NO];
            [pad setValue:@NO forKey:@"tap"];
        }
    } @finally {
        root.view.frame = original;
        root.view.autoresizingMask = originalMask;
        [root.view setNeedsLayout];
        [root.view layoutIfNeeded];
    }
}

- (void)testResizingReleasesHeldInputAndUpdatesVideoTouchCoordinates {
    const CGRect windows[] = {CGRectMake(0, 0, 1024, 768), CGRectMake(0, 0, 320, 480),
                              CGRectMake(0, 0, 640, 360), CGRectMake(0, 0, 500, 500)};
    UIView *pad = [self padForLayout:dm_layout(windows[0], UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9) bounds:windows[0]];
    for (NSUInteger i = 0; i < sizeof windows / sizeof windows[0]; i++) {
        CGRect bounds = windows[i];
        DmLayout layout = dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);
        pad.frame = bounds;
        dm_gamepad_arrange(pad, layout);
        [pad layoutIfNeeded];
        XCTAssertEqual(duo_harness_input().buttons, 0);
        XCTAssertEqual(duo_harness_input().touch_count, 0);
        XCTAssertEqualWithAccuracy(layout.game.size.width / layout.game.size.height, 16.0 / 9.0, 0.001);
        [self assertButton:DM_BTN_A at:[self controlCenterNamed:@"A" inPad:pad] onPad:pad time:i + 1];
        // Tap mode isolates the game's touch viewport from the 3D right-stick gesture area.
        [pad setValue:@YES forKey:@"tap"];
        DuoFakeTouch *touch = [self touchAt:CGPointMake(CGRectGetMidX(layout.game), CGRectGetMidY(layout.game)) time:i + 1];
        [self beginTouches:@[touch] onPad:pad];
        DuoHarnessInput input = duo_harness_input();
        XCTAssertEqual(input.touch_count, 1);
        XCTAssertEqualWithAccuracy(input.touches[0].x, 0.5, 0.001);
        XCTAssertEqualWithAccuracy(input.touches[0].y, 0.5, 0.001);
        [pad setValue:@NO forKey:@"tap"];
    }
    dm_gamepad_arrange(pad, dm_layout(windows[0], UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9));
    XCTAssertEqual(duo_harness_input().touch_count, 0);
}

- (void)testDuoPortraitKeepsOnlyTopSafeArea {
    CGRect portrait = CGRectMake(0, 0, 744, 1133);
    UIEdgeInsets safe = UIEdgeInsetsMake(54, 20, 34, 24);
    UIEdgeInsets duo = dm_game_safe_insets(portrait, safe, YES);
    XCTAssertTrue(UIEdgeInsetsEqualToEdgeInsets(duo, UIEdgeInsetsMake(54, 0, 0, 0)));
    XCTAssertTrue(UIEdgeInsetsEqualToEdgeInsets(dm_game_safe_insets(portrait, safe, NO), safe));
    XCTAssertTrue(UIEdgeInsetsEqualToEdgeInsets(dm_game_safe_insets(CGRectMake(0, 0, 1133, 744), safe, YES), safe));
    DmLayout layout = dm_layout(portrait, duo, NO, CGRectNull, DM_PICTURE_16_9);
    XCTAssertEqual(CGRectGetMinX(layout.controls), 0);
    XCTAssertEqual(CGRectGetMaxX(layout.controls), 744);
    XCTAssertEqual(CGRectGetMaxY(layout.controls), 1133);
    XCTAssertGreaterThanOrEqual(CGRectGetMinY(layout.game), 54);
}



- (void)testRootOrientationMaskRemainsStableAcrossHingeStatuses {
    UIViewController *root = [self harnessRootViewController];
    XCTAssertNotNil(root);
    if (!root) return;
    UIInterfaceOrientationMask expectedMask = UIInterfaceOrientationMaskAll;
    XCTAssertEqual(root.supportedInterfaceOrientations, expectedMask);

#if DUO_HARNESS_HAS_NATIVE_POSE_API
    if (@available(iOS 27.1, *)) {
        SEL hingeCallback = @selector(hingeChanged:);
        XCTAssertTrue([root respondsToSelector:hingeCallback]);
        if (![root respondsToSelector:hingeCallback]) return;
        Class hingeClass = NSClassFromString(@"UIHingeInteraction");
        BOOL installed = NO;
        for (id interaction in root.view.interactions) if ([interaction isKindOfClass:hingeClass]) installed = YES;
        XCTAssertTrue(installed, @"The production root must observe native hinge state for layout only");

        [(id)root hingeChanged:nil];
        XCTAssertEqual(root.supportedInterfaceOrientations, expectedMask);
        XCTAssertEqualObjects([root valueForKey:@"partiallyOpen"], @NO);

        DuoFakeHinge *hinge = [DuoFakeHinge new];
        const NSInteger statuses[] = {UIHingeStatusClosed, UIHingeStatusUnknown,
                                      UIHingeStatusPartiallyOpen, UIHingeStatusFullyOpen};
        for (NSUInteger i = 0; i < sizeof statuses / sizeof statuses[0]; i++) {
            hinge.status = statuses[i];
            [(id)root hingeChanged:hinge];
            XCTAssertEqual(root.supportedInterfaceOrientations, expectedMask,
                           @"Hinge status %ld must not change the device's supported orientations", (long)statuses[i]);
            XCTAssertEqualObjects([root valueForKey:@"partiallyOpen"],
                                  @(statuses[i] == UIHingeStatusPartiallyOpen));
        }
    }
#endif

    NSData *plist = [NSData dataWithContentsOfURL:[NSBundle.mainBundle URLForResource:@"Info" withExtension:@"plist"]];
    NSDictionary *info = [NSPropertyListSerialization propertyListWithData:plist options:0 format:nil error:nil];
    NSSet *landscape = [NSSet setWithArray:@[@"UIInterfaceOrientationLandscapeLeft", @"UIInterfaceOrientationLandscapeRight"]];
    XCTAssertEqualObjects([NSSet setWithArray:info[@"UISupportedInterfaceOrientations"]], landscape);
    NSSet *all = [landscape setByAddingObjectsFromSet:[NSSet setWithArray:@[@"UIInterfaceOrientationPortrait", @"UIInterfaceOrientationPortraitUpsideDown"]]];
    XCTAssertEqualObjects([NSSet setWithArray:info[@"UISupportedInterfaceOrientations~ipad"]], all);
    XCTAssertNil(info[@"UIRequiresFullScreen"]);

}

- (void)testInactiveNativeDivisionCanDriveSeparatedLayout {
#if DUO_HARNESS_HAS_NATIVE_POSE_API
    if (@available(iOS 27.1, *)) {
        UIViewController *root = [self harnessRootViewController];
        XCTAssertNotNil(root);
        SEL hingeCallback = @selector(hingeChanged:);
        XCTAssertTrue([root respondsToSelector:hingeCallback]);
        if (![root respondsToSelector:hingeCallback]) return;

        UIView *view = root.view;
        Class originalClass = DuoHarnessInstallReservedRegionProbe(view);
        XCTAssertNotNil(originalClass);
        if (!originalClass) return;
        CGRect bounds = view.bounds;
        DuoFakeReservedRegion *region = [DuoFakeReservedRegion new];
        region.frame = CGRectMake(CGRectGetMinX(bounds), CGRectGetMidY(bounds) - 12, CGRectGetWidth(bounds), 24);
        region.identifier = [NSObject new];
        region.kind = UIViewReservedRegionKind.divisionRegionKind;
        region.active = NO;
        gDuoHarnessReservedRegionView = view;
        gDuoHarnessReservedRegion = region;
        gDuoHarnessSawIncludeInactiveDivisionQuery = NO;
        @try {
            DuoFakeHinge *hinge = [DuoFakeHinge new];
            hinge.status = UIHingeStatusPartiallyOpen;
            hinge.angle = 2.25;
            [(id)root hingeChanged:hinge];
            [view setNeedsUpdateConstraints]; [view updateConstraintsIfNeeded];
            [root viewDidLayoutSubviews];
            [view setNeedsLayout]; [view layoutIfNeeded];

            DmLayout expected = dm_layout(view.bounds, dm_game_safe_insets(view.bounds, view.safeAreaInsets, YES), YES, region.frame, DM_PICTURE_16_9);
            UIView *game = [root valueForKey:@"game"];
            XCTAssertTrue(gDuoHarnessSawIncludeInactiveDivisionQuery,
                          @"The root must query UIKit's IncludeInactive option for the division boundary");
            XCTAssertFalse(region.isActive, @"This boundary case must use an inactive native division");
            XCTAssertTrue(expected.separated);
            XCTAssertTrue(DuoRectsMatch(game.frame, expected.game),
                          @"An inactive but valid horizontal division should still separate the panels");

            hinge.status = UIHingeStatusFullyOpen;
            [(id)root hingeChanged:hinge];
            [root viewDidLayoutSubviews];
            DmLayout fullyOpen = dm_layout(view.bounds, dm_game_safe_insets(view.bounds, view.safeAreaInsets, YES), NO, region.frame, DM_PICTURE_16_9);
            XCTAssertEqual(fullyOpen.separated, view.bounds.size.height > view.bounds.size.width,
                           @"A fully-open landscape display overlays while portrait remains separated");
            XCTAssertTrue(DuoRectsMatch(game.frame, fullyOpen.game),
                          @"Fully-open layout follows the stable portrait-split, landscape-overlay policy");
        } @finally {
            object_setClass(view, originalClass);
            gDuoHarnessReservedRegionView = nil;
            gDuoHarnessReservedRegion = nil;
            gDuoHarnessSawIncludeInactiveDivisionQuery = NO;
            [(id)root hingeChanged:nil];
        }
    } else {
        XCTSkip(@"Reserved division regions are available from iOS 27.1");
    }
#else
    XCTSkip(@"This SDK does not contain UIView reserved-region queries");
#endif
}



- (UIViewController *)harnessRootViewController {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) if (window.isKeyWindow) return window.rootViewController;
    }
    return nil;
}

- (DmLayout)separatedLayout:(CGRect)bounds {
    return dm_layout(bounds, UIEdgeInsetsZero, YES, CGRectMake(0, bounds.size.height * 0.48, bounds.size.width, 24), DM_PICTURE_16_9);
}

- (UIView *)padForLayout:(DmLayout)layout bounds:(CGRect)bounds {
    UIView *pad = dm_gamepad_view(bounds);
    dm_gamepad_arrange(pad, layout);
    [pad setNeedsLayout];
    [pad layoutIfNeeded];
    return pad;
}

- (DmLayout)portraitControlLayoutForBounds:(CGRect)bounds insets:(UIEdgeInsets)insets division:(CGRect)division {
    DmLayout layout = dm_layout(bounds, insets, NO, division, DM_PICTURE_16_9);
    CGRect safe = UIEdgeInsetsInsetRect(bounds, insets);
    CGFloat controlsTop = CGRectGetMinY(layout.controls);
    layout.controls = CGRectMake(CGRectGetMinX(safe), controlsTop, safe.size.width,
                                 MAX(0, CGRectGetMaxY(safe) - controlsTop));
    return layout;
}

- (void)collectShapePathBoundsInLayer:(CALayer *)layer result:(NSMutableArray<NSValue *> *)result {
    if ([layer isKindOfClass:CAShapeLayer.class]) {
        CGPathRef path = ((CAShapeLayer *)layer).path;
        if (path) [result addObject:[NSValue valueWithCGRect:CGPathGetBoundingBox(path)]];
    }
    for (CALayer *child in layer.sublayers) [self collectShapePathBoundsInLayer:child result:result];
}

- (CGRect)dpadBoundsInPad:(UIView *)pad {
    CALayer *controls = pad.layer.sublayers.firstObject;
    NSArray<CALayer *> *subs = controls.sublayers;
    CGRect box = CGRectNull;
    for (NSUInteger i = subs.count >= 4 ? subs.count - 4 : 0; i < subs.count; i++) {
        CAShapeLayer *arm = (CAShapeLayer *)subs[i];
        if (![arm isKindOfClass:CAShapeLayer.class] || !arm.path) continue;
        CGRect armBox = CGPathGetPathBoundingBox(arm.path);
        box = CGRectIsNull(box) ? armBox : CGRectUnion(box, armBox);
    }
    return box;
}

- (CGRect)largestShapePathBoundsInLayer:(CALayer *)layer {
    NSMutableArray<NSValue *> *bounds = [NSMutableArray array];
    [self collectShapePathBoundsInLayer:layer result:bounds];
    CGRect largest = CGRectNull;
    CGFloat largestArea = 0;
    for (NSValue *value in bounds) {
        CGRect candidate = value.CGRectValue;
        CGFloat area = candidate.size.width * candidate.size.height;
        if (area > largestArea) { largest = candidate; largestArea = area; }
    }
    return largest;
}

- (CGPoint)faceDiamondCenterInPad:(UIView *)pad {
    CGPoint sum = CGPointZero;
    for (NSString *name in @[@"A", @"B", @"X", @"Y"]) {
        CGPoint center = [self controlCenterNamed:name inPad:pad];
        sum.x += center.x; sum.y += center.y;
    }
    return CGPointMake(sum.x / 4, sum.y / 4);
}

- (DuoFakeTouch *)touchAt:(CGPoint)point time:(NSTimeInterval)time {
    DuoFakeTouch *touch = [DuoFakeTouch new];
    touch.point = point; touch.timestamp = time;
    return touch;
}

- (void)beginTouches:(NSArray<DuoFakeTouch *> *)touches onPad:(UIView *)pad { [self beginTouches:touches onPad:pad event:nil]; }

- (void)beginTouches:(NSArray<DuoFakeTouch *> *)touches onPad:(UIView *)pad event:(UIEvent *)event {
    [pad touchesBegan:(NSSet<UITouch *> *)[NSSet setWithArray:touches] withEvent:event];
}

- (void)moveTouch:(DuoFakeTouch *)touch to:(CGPoint)point onPad:(UIView *)pad {
    touch.point = point;
    [pad touchesMoved:(NSSet<UITouch *> *)[NSSet setWithObject:touch] withEvent:nil];
}

- (void)endTouches:(NSArray<DuoFakeTouch *> *)touches onPad:(UIView *)pad cancelled:(BOOL)cancelled {
    NSSet<UITouch *> *set = (NSSet<UITouch *> *)[NSSet setWithArray:touches];
    if (cancelled) [pad touchesCancelled:set withEvent:nil];
    else [pad touchesEnded:set withEvent:nil];
}

- (CGPoint)faceAIn:(DmLayout)layout bounds:(CGRect)bounds {
    CGRect safe = CGRectIntersection(layout.controls, UIEdgeInsetsInsetRect(bounds, UIEdgeInsetsZero));
    CGFloat u = layout.separated ? MIN(MIN(safe.size.height / 430.0, safe.size.width / 700.0), 1.3) : MIN(bounds.size.height / 430.0, 1.3);
    if (layout.separated && bounds.size.height > bounds.size.width) {
        CGPoint faceCenter = CGPointMake(CGRectGetMinX(safe) + 0.72 * safe.size.width,
                                         CGRectGetMinY(safe) + 0.58 * safe.size.height);
        return CGPointMake(faceCenter.x + 50 * u, faceCenter.y);
    }
    return CGPointMake(CGRectGetMaxX(safe) - 81 * u + 50 * u, CGRectGetMaxY(safe) - 82 * u);
}

- (CATextLayer *)textLayerNamed:(NSString *)name inLayer:(CALayer *)layer {
    if ([layer isKindOfClass:CATextLayer.class] && [(id)((CATextLayer *)layer).string isEqual:name]) return (CATextLayer *)layer;
    for (CALayer *child in layer.sublayers) {
        CATextLayer *found = [self textLayerNamed:name inLayer:child];
        if (found) return found;
    }
    return nil;
}

- (CAShapeLayer *)menuButtonInPad:(UIView *)pad {   // drawn beside the other controls' layer, so it stays while they are hidden
    CAShapeLayer *menu = [pad valueForKey:@"swap"];
    XCTAssertTrue([menu isKindOfClass:CAShapeLayer.class] && menu.path != NULL, @"Expected the gamepad's menu button");
    return menu;
}

- (CGPoint)menuCenterInPad:(UIView *)pad {
    CGRect r = CGPathGetBoundingBox([self menuButtonInPad:pad].path);
    return CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
}

- (CGPoint)controlCenterNamed:(NSString *)name inPad:(UIView *)pad {
    CATextLayer *label = [self textLayerNamed:name inLayer:pad.layer];
    XCTAssertNotNil(label, @"Expected a visible control label named %@", name);
    return CGPointMake(CGRectGetMidX(label.frame), CGRectGetMidY(label.frame));
}

- (CGRect)controlPathBoundsNamed:(NSString *)name inPad:(UIView *)pad {
    CATextLayer *label = [self textLayerNamed:name inLayer:pad.layer];
    XCTAssertNotNil(label, @"Expected a visible control label named %@", name);
    CAShapeLayer *shape = (CAShapeLayer *)label.superlayer;
    XCTAssertTrue(shape.path != NULL, @"Expected the control to have a rendered path");
    return CGPathGetBoundingBox(shape.path);
}

- (BOOL)controlNamed:(NSString *)name containsPoint:(CGPoint)point inPad:(UIView *)pad {
    CATextLayer *label = [self textLayerNamed:name inLayer:pad.layer];
    XCTAssertNotNil(label, @"Expected a visible control label named %@", name);
    CAShapeLayer *shape = (CAShapeLayer *)label.superlayer;
    XCTAssertTrue(shape.path != NULL, @"Expected the control to have a rendered path");
    return CGPathContainsPoint(shape.path, NULL, point, false);
}

- (void)assertButton:(uint64_t)button at:(CGPoint)point onPad:(UIView *)pad time:(NSTimeInterval)time {
    DuoFakeTouch *touch = [self touchAt:point time:time];
    [self beginTouches:@[touch] onPad:pad];
    DuoHarnessInput input = duo_harness_input();
    XCTAssertEqual(input.buttons, button, @"The enlarged hit area should select exactly the nearest button");
    [self endTouches:@[touch] onPad:pad cancelled:NO];
}

- (void)testSimultaneousFaceButtonsAndVideoTouchKeepIndependentSlots {
    CGRect bounds = CGRectMake(0, 0, 390, 844);
    DmLayout layout = [self separatedLayout:bounds];
    UIView *pad = [self padForLayout:layout bounds:bounds];
    CGPoint a = [self faceAIn:layout bounds:bounds];
    CGFloat u = MIN(MIN(layout.controls.size.height / 430.0, layout.controls.size.width / 700.0), 1.3);
    CGPoint b = CGPointMake(a.x - 50 * u, a.y + 50 * u);
    CGPoint video = CGPointMake(CGRectGetMidX(layout.game), CGRectGetMidY(layout.game));
    DuoFakeTouch *ta = [self touchAt:a time:1], *tb = [self touchAt:b time:1], *tv = [self touchAt:video time:1];

    [self beginTouches:@[ta, tb, tv] onPad:pad];
    DuoHarnessInput input = duo_harness_input();
    XCTAssertEqual(input.buttons & (DM_BTN_A | DM_BTN_B), DM_BTN_A | DM_BTN_B);
    XCTAssertEqual(input.touch_count, 1);
    XCTAssertEqualWithAccuracy(input.touches[0].x, 0.5, 0.001);
    XCTAssertEqualWithAccuracy(input.touches[0].y, 0.5, 0.001);

    [self endTouches:@[ta] onPad:pad cancelled:NO];
    input = duo_harness_input();
    XCTAssertEqual(input.buttons & DM_BTN_A, 0);
    XCTAssertNotEqual(input.buttons & DM_BTN_B, 0);
    XCTAssertEqual(input.touch_count, 1);

    [self endTouches:@[tb, tv] onPad:pad cancelled:YES];
    input = duo_harness_input();
    XCTAssertEqual(input.buttons, 0);
    XCTAssertEqual(input.touch_count, 0);
}

- (void)testVideoCoordinatesClampAtCornersAndIgnoreFoldAndControlArea {
    CGRect bounds = CGRectMake(0, 0, 390, 844);
    DmLayout layout = [self separatedLayout:bounds];
    UIView *pad = [self padForLayout:layout bounds:bounds];
    DuoFakeTouch *touch = [self touchAt:CGPointMake(CGRectGetMinX(layout.game), CGRectGetMinY(layout.game)) time:1];
    [self beginTouches:@[touch] onPad:pad];
    DuoHarnessInput input = duo_harness_input();
    XCTAssertEqual(input.touch_count, 1);
    XCTAssertEqualWithAccuracy(input.touches[0].x, 0, 0.001);
    XCTAssertEqualWithAccuracy(input.touches[0].y, 0, 0.001);

    [self moveTouch:touch to:CGPointMake(CGRectGetMidX(layout.game), CGRectGetMidY(layout.game)) onPad:pad];
    input = duo_harness_input();
    XCTAssertEqual(input.touches[0].id, 0);
    XCTAssertEqualWithAccuracy(input.touches[0].x, 0.5, 0.001);
    XCTAssertEqualWithAccuracy(input.touches[0].y, 0.5, 0.001);

    [self moveTouch:touch to:CGPointMake(CGRectGetMaxX(layout.game) - 0.001, CGRectGetMaxY(layout.game) - 0.001) onPad:pad];
    input = duo_harness_input();
    XCTAssertEqualWithAccuracy(input.touches[0].x, 0.999, 0.001);
    XCTAssertEqualWithAccuracy(input.touches[0].y, 0.999, 0.001);

    [self endTouches:@[touch] onPad:pad cancelled:NO];
    DuoFakeTouch *foldGap = [self touchAt:CGPointMake(CGRectGetMidX(bounds), CGRectGetMinY(layout.controls) - 10) time:2];
    [self beginTouches:@[foldGap] onPad:pad];
    input = duo_harness_input();
    XCTAssertEqual(input.touch_count, 0);
    XCTAssertEqual(input.buttons, 0);
    [self endTouches:@[foldGap] onPad:pad cancelled:NO];

    CGRect lower = layout.controls;
    // The lower-panel midpoint can now fall on the portrait D-pad. Use the bottom-centre
    // safe-area strip, clear of the anchored thumb groups, to verify controls do not claim it.
    DuoFakeTouch *outside = [self touchAt:CGPointMake(CGRectGetMidX(lower), CGRectGetMaxY(lower) - 10) time:2];
    [self beginTouches:@[outside] onPad:pad];
    input = duo_harness_input();
    XCTAssertEqual(input.touch_count, 0);
    XCTAssertEqual(input.buttons, 0);
    [self endTouches:@[outside] onPad:pad cancelled:NO];

    DuoFakeTouch *rightThirdVideo = [self touchAt:CGPointMake(CGRectGetMaxX(layout.game) - 1, CGRectGetMidY(layout.game)) time:3];
    [self beginTouches:@[rightThirdVideo] onPad:pad];
    input = duo_harness_input();
    XCTAssertEqual(input.touch_count, 1);
    XCTAssertEqual(input.rx, 0);
    XCTAssertEqual(input.ry, 0);
    XCTAssertEqualWithAccuracy(input.touches[0].x, 0.997, 0.002);
    XCTAssertEqualWithAccuracy(input.touches[0].y, 0.5, 0.001);
    [self endTouches:@[rightThirdVideo] onPad:pad cancelled:NO];
}

- (void)testNoOpArrangePreservesHeldInputs {
    CGRect bounds = CGRectMake(0, 0, 390, 844);
    DmLayout separated = [self separatedLayout:bounds];
    UIView *pad = [self padForLayout:separated bounds:bounds];
    DuoFakeTouch *video = [self touchAt:CGPointMake(CGRectGetMidX(separated.game), CGRectGetMidY(separated.game)) time:1];
    DuoFakeTouch *button = [self touchAt:[self faceAIn:separated bounds:bounds] time:1];
    [self beginTouches:@[video, button] onPad:pad];

    dm_gamepad_arrange(pad, separated);
    DuoHarnessInput input = duo_harness_input();
    XCTAssertNotEqual(input.buttons & DM_BTN_A, 0);
    XCTAssertEqual(input.touch_count, 1);
    XCTAssertEqualWithAccuracy(input.touches[0].x, 0.5, 0.001);
    XCTAssertEqualWithAccuracy(input.touches[0].y, 0.5, 0.001);
    [self endTouches:@[video, button] onPad:pad cancelled:NO];
}

- (void)testPoseChangeReleasesHeldButtonAndGameTouch {
    CGRect bounds = CGRectMake(0, 0, 390, 844);
    DmLayout separated = [self separatedLayout:bounds];
    UIView *pad = [self padForLayout:separated bounds:bounds];
    DuoFakeTouch *video = [self touchAt:CGPointMake(CGRectGetMidX(separated.game), CGRectGetMidY(separated.game)) time:1];
    DuoFakeTouch *button = [self touchAt:[self faceAIn:separated bounds:bounds] time:1];
    [self beginTouches:@[video, button] onPad:pad];
    XCTAssertNotEqual(duo_harness_input().buttons & DM_BTN_A, 0);
    XCTAssertEqual(duo_harness_input().touch_count, 1);

    dm_gamepad_arrange(pad, dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9));
    DuoHarnessInput input = duo_harness_input();
    XCTAssertEqual(input.buttons, 0);
    XCTAssertEqual(input.touch_count, 0);
    [self endTouches:@[video, button] onPad:pad cancelled:NO];
}

- (void)testConnectedVirtualControllerKeepsVideoTouchAndMapsPhysicalButtons {
    if (@available(iOS 17.0, *)) {
        [self setHarnessControllers:nil notification:nil];
        CGRect bounds = CGRectMake(0, 0, 844, 390);
        DmLayout layout = dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);
        UIView *pad = [self padForLayout:layout bounds:bounds];
        GCVirtualControllerConfiguration *config = [GCVirtualControllerConfiguration new];
        config.hidden = YES;
        config.elements = [NSSet setWithArray:@[GCInputButtonA, GCInputButtonB, GCInputButtonX, GCInputButtonY,
                                                 GCInputLeftShoulder, GCInputRightShoulder, GCInputButtonMenu,
                                                 GCInputLeftThumbstick, GCInputRightThumbstick, GCInputDirectionPad]];
        GCVirtualController *controller = [[GCVirtualController alloc] initWithConfiguration:config];
        XCTestExpectation *connected = [self expectationWithDescription:@"virtual controller connected"];
        __block NSError *connectError;
        [controller connectWithReplyHandler:^(NSError *error) { connectError = error; [connected fulfill]; }];
        [self waitForExpectations:@[connected] timeout:5];
        if (connectError || !controller.controller.extendedGamepad) {
            [controller disconnect];
            XCTSkip(@"Simulator virtual extended gamepad is unavailable");
        }
        [self setHarnessControllers:@[controller.controller] notification:GCControllerDidConnectNotification];

        [controller setValue:1 forButtonElement:GCInputButtonB];
        NSPredicate *hasA = [NSPredicate predicateWithBlock:^BOOL(id object, NSDictionary *bindings) {
            (void)object; (void)bindings; return (duo_harness_state().players[0].buttons & DM_BTN_A) != 0;
        }];
        [self expectationForPredicate:hasA evaluatedWithObject:self handler:nil];
        [self waitForExpectationsWithTimeout:5 handler:nil];

        CGRect portrait = CGRectMake(0, 0, 390, 844);
        DmLayout separated = [self separatedLayout:portrait];
        pad.frame = portrait;
        dm_gamepad_arrange(pad, separated);
        [pad setNeedsLayout]; [pad layoutIfNeeded];
        XCTAssertNotEqual(duo_harness_state().players[0].buttons & DM_BTN_A, 0,
                          @"Changing the UI pose must preserve player one's controller state");

        DuoFakeTouch *video = [self touchAt:CGPointMake(CGRectGetMidX(separated.game), CGRectGetMidY(separated.game)) time:1];
        [self beginTouches:@[video] onPad:pad];
        DuoHarnessInput input = duo_harness_input();
        XCTAssertNotEqual(duo_harness_state().players[0].buttons & DM_BTN_A, 0);
        XCTAssertEqual(input.touch_count, 1);
        XCTAssertEqualWithAccuracy(input.touches[0].x, 0.5, 0.001);
        XCTAssertEqualWithAccuracy(input.touches[0].y, 0.5, 0.001);
        [self endTouches:@[video] onPad:pad cancelled:NO];
        [controller setValue:0 forButtonElement:GCInputButtonB];
        [self setHarnessControllers:@[] notification:GCControllerDidDisconnectNotification];
        [controller disconnect];
    } else {
        XCTSkip(@"Virtual controllers require iOS 17 or later");
    }
}


- (void)testLiveJoyConMapsSidewaysAndKeepsItsOwnPlayer {
    CGRect bounds = CGRectMake(0, 0, 844, 390);
    [self padForLayout:dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9) bounds:bounds];
    DuoLiveController *joy = [[DuoLiveController alloc] initWithCategory:@"Nintendo Switch Joy-Con (R)"];
    DuoLiveController *remote = [[DuoLiveController alloc] initWithCategory:@"Siri Remote"];
    [self setHarnessControllers:@[(GCController *)joy, (GCController *)remote] notification:GCControllerDidConnectNotification];
    XCTAssertEqual(duo_harness_state().connected_players, 1u);
    XCTAssertNil(remote.input.elementValueDidChangeHandler);

    NSArray *names = @[GCInputButtonX, GCInputButtonA, GCInputButtonY, GCInputButtonB,
                       GCInputLeftShoulder, GCInputRightShoulder, GCInputButtonMenu];
    const uint64_t mapped[] = {DM_BTN_A, DM_BTN_B, DM_BTN_X, DM_BTN_Y, DM_BTN_L, DM_BTN_R, DM_BTN_PLUS};
    for (NSUInteger i = 0; i < names.count; i++) {
        [joy.input setPressed:YES button:names[i]];
        XCTAssertEqual(duo_harness_state().players[0].buttons, mapped[i]);
        [joy.input setPressed:NO button:names[i]];
        XCTAssertEqual(duo_harness_state().players[0].buttons, 0u);
    }
    [joy.input moveX:1 y:-1];
    DuoHarnessPlayerInput player = duo_harness_state().players[0];
    XCTAssertEqual(player.lx, 32767);
    XCTAssertEqual(player.ly, -32767);
    XCTAssertEqual(player.rx, 0);
    XCTAssertEqual(player.ry, 0);

    GCController *extended = [GCController controllerWithExtendedGamepad];
    [self setHarnessControllers:@[extended, (GCController *)joy] notification:GCControllerDidConnectNotification];
    uint32_t other = duo_harness_state().connected_players & ~1u;
    XCTAssertEqual(__builtin_popcount(other), 1);
    if (other) {
        int slot = __builtin_ctz(other);
        [self deliverSnapshotChangeFor:extended button:extended.extendedGamepad.buttonB value:1];
        [joy.input setPressed:YES button:GCInputButtonA];
        XCTAssertEqual(duo_harness_state().players[0].buttons, DM_BTN_B);
        XCTAssertEqual(duo_harness_state().players[slot].buttons, DM_BTN_A);

        DuoLiveHandler stale = joy.input.elementValueDidChangeHandler;
        [self setHarnessControllers:@[extended] notification:GCControllerDidDisconnectNotification];
        XCTAssertNil(joy.input.elementValueDidChangeHandler);
        if (stale) stale((id)joy.input, (id)joy.input.buttons[GCInputButtonA]);
        DuoHarnessState state = duo_harness_state();
        XCTAssertEqual(state.connected_players, other);
        XCTAssertEqual(state.players[0].buttons, 0u);
        XCTAssertEqual(state.players[0].lx, 0);
        XCTAssertEqual(state.players[slot].buttons, DM_BTN_A);
    }
    [self setHarnessControllers:@[] notification:GCControllerDidDisconnectNotification];
}

- (void)testLiveJoyConsJoinOnButtonAndKeepPromptInputOutOfGame {
    UIWindow *window = [self harnessRootViewController].view.window;
    XCTAssertTrue(window && front_metal_layer());
    if (!window || !front_metal_layer()) return;

    const char *env = getenv("DM_PAD_PRESS_TO_JOIN");
    NSString *saved = env ? @(env) : nil;
    setenv("DM_PAD_PRESS_TO_JOIN", "1", 1);
    CGRect bounds = window.bounds;
    [self padForLayout:dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9) bounds:bounds];
    if (saved) setenv("DM_PAD_PRESS_TO_JOIN", saved.UTF8String, 1);
    else unsetenv("DM_PAD_PRESS_TO_JOIN");

    DuoLiveController *left = [[DuoLiveController alloc] initWithCategory:@"Nintendo Switch Joy-Con (L)"];
    DuoLiveController *right = [[DuoLiveController alloc] initWithCategory:@"Nintendo Switch Joy-Con (R)"];
    left.playerIndex = GCControllerPlayerIndex3;
    [self setHarnessControllers:@[(GCController *)right, (GCController *)left] notification:GCControllerDidConnectNotification];
    XCTAssertEqual(duo_harness_state().connected_players, 0u);
    XCTAssertEqual(left.playerIndex, GCControllerPlayerIndexUnset, @"Waiting controllers must clear any stale player index");
    XCTAssertEqual(right.playerIndex, GCControllerPlayerIndexUnset);
    [left.input moveX:1 y:0];
    [left.input setPressed:YES button:GCInputButtonHome];
    XCTAssertEqual(duo_harness_state().connected_players, 0u, @"Stick and system Home must not join a player");
    [left.input setPressed:YES button:GCInputLeftShoulder];
    XCTAssertEqual(duo_harness_state().connected_players, 1u, @"First press gets player 1 even when listed second");
    XCTAssertEqual(left.playerIndex, GCControllerPlayerIndex1);
    XCTAssertEqual(duo_harness_state().players[0].buttons, DM_BTN_L);

    NSUInteger originalSubviews = window.subviews.count;
    XCTestExpectation *closed = [self expectationWithDescription:@"controller prompt returns"];
    __block int result = -1;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        result = front_ctrl_support(2, 2);
        [closed fulfill];
    });
    NSPredicate *shown = [NSPredicate predicateWithBlock:^BOOL(UIWindow *candidate, NSDictionary *bindings) {
        (void)bindings; return candidate.subviews.count > originalSubviews;
    }];
    XCTNSPredicateExpectation *open = [[XCTNSPredicateExpectation alloc] initWithPredicate:shown object:window];
    XCTAssertEqual([XCTWaiter waitForExpectations:@[open] timeout:5], XCTWaiterResultCompleted);
    XCTAssertEqual(duo_harness_state().players[0].buttons, 0u);
    [right.input setPressed:YES button:GCInputButtonA];   // Switch B joins the second player and completes the prompt
    [self waitForExpectations:@[closed] timeout:5];
    XCTAssertEqual(result, 1);
    XCTAssertEqual(duo_harness_state().connected_players, 3u);
    XCTAssertEqual(right.playerIndex, GCControllerPlayerIndex2);
    XCTAssertEqual(duo_harness_state().players[1].buttons, 0u, @"The button that closed the prompt is held back until release");
    [right.input setPressed:NO button:GCInputButtonA];
    XCTAssertEqual(duo_harness_state().players[0].buttons, DM_BTN_L, @"Both players' current input is restored on release");
    [right.input setPressed:YES button:GCInputButtonA];
    XCTAssertEqual(duo_harness_state().players[1].buttons, DM_BTN_B);
    [self setHarnessControllers:@[] notification:GCControllerDidDisconnectNotification];
    XCTAssertEqual(left.playerIndex, GCControllerPlayerIndexUnset);
    XCTAssertEqual(right.playerIndex, GCControllerPlayerIndexUnset);
}

- (void)testControllersKeepIndependentPlayersAndLayoutKeepsMotionState {
    if (@available(iOS 13.0, *)) {
        GCController *first = [GCController controllerWithExtendedGamepad];
        GCController *second = [GCController controllerWithExtendedGamepad];
        XCTAssertTrue(first.isSnapshot);
        XCTAssertTrue(second.isSnapshot);
        [self setHarnessControllers:@[first, second] notification:GCControllerDidConnectNotification];
        XCTAssertEqual(first.playerIndex, GCControllerPlayerIndex1);
        XCTAssertEqual(second.playerIndex, GCControllerPlayerIndex2);

        CGRect bounds = CGRectMake(0, 0, 844, 390);
        UIView *pad = [self padForLayout:dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9) bounds:bounds];
        [self deliverSnapshotChangeFor:first button:first.extendedGamepad.buttonB value:1];
        [self deliverSnapshotChangeFor:second button:second.extendedGamepad.buttonA value:1];
        DuoHarnessState state = duo_harness_state();
        XCTAssertEqual(state.connected_players, 0x3);
        XCTAssertEqual(state.players[0].buttons, DM_BTN_A);
        XCTAssertEqual(state.players[1].buttons, DM_BTN_B);
        GCExtendedGamepadValueChangedHandler staleFirstHandler = first.extendedGamepad.valueChangedHandler;

        const float acceleration[] = {0.25f, -0.5f, 0.75f};
        const float rotation[] = {-1.0f, 2.0f, -3.0f};
        dm_motion_set(1, acceleration, rotation);
        CGRect portrait = CGRectMake(0, 0, 390, 844);
        DmLayout separated = [self separatedLayout:portrait];
        pad.frame = portrait;
        dm_gamepad_arrange(pad, separated);
        [pad layoutIfNeeded];
        state = duo_harness_state();
        XCTAssertEqual(state.connected_players, 0x3);
        XCTAssertEqual(state.players[0].buttons, DM_BTN_A);
        XCTAssertEqual(state.players[1].buttons, DM_BTN_B);
        XCTAssertEqual(state.controller_motion_mask & (1u << 1), 1u << 1,
                       @"Changing the UI pose must not clear player two's motion source");
        for (NSUInteger axis = 0; axis < 3; axis++) {
            XCTAssertEqualWithAccuracy(state.controller_motion[1].acceleration[axis], acceleration[axis], 0.001);
            XCTAssertEqualWithAccuracy(state.controller_motion[1].rotation[axis], rotation[axis], 0.001);
        }

        // Reordering the connected-controller snapshot must not move either player's slot.
        [self setHarnessControllers:@[second, first] notification:GCControllerDidConnectNotification];
        [self setHarnessControllers:@[second] notification:GCControllerDidDisconnectNotification];
        XCTAssertEqual(first.playerIndex, GCControllerPlayerIndexUnset);
        XCTAssertEqual(second.playerIndex, GCControllerPlayerIndex2);
        state = duo_harness_state();
        XCTAssertEqual(state.connected_players, 0x2);
        XCTAssertEqual(state.players[0].buttons, 0);
        XCTAssertEqual(state.players[1].buttons, DM_BTN_B);
        XCTAssertEqual(state.controller_motion_mask & 0x3, 0x2,
                       @"Disconnecting player one must leave player two's motion source intact");
        if (staleFirstHandler) staleFirstHandler(first.extendedGamepad, first.extendedGamepad.buttonB);
        state = duo_harness_state();
        XCTAssertEqual(state.players[0].buttons, 0,
                       @"A queued callback from the disconnected controller must not reclaim its slot");
        XCTAssertEqual(state.players[1].buttons, DM_BTN_B);

        [self setHarnessControllers:@[] notification:GCControllerDidDisconnectNotification];
        XCTAssertEqual(second.playerIndex, GCControllerPlayerIndexUnset);
        state = duo_harness_state();
        XCTAssertEqual(state.connected_players, 0);
        XCTAssertEqual(state.players[1].buttons, 0);
        XCTAssertEqual(state.controller_motion_mask & (1u << 1), 0,
                       @"Disconnecting player two clears its motion source");
    }
}

// Rotation (DM_ROTATION): the view controllers' mask and the app's, which replaces the Info.plist list (main.m), so a phone can be locked upright
- (void)testRotationSettingSetsTheOrientationMasks {
    const UIInterfaceOrientationMask all = UIInterfaceOrientationMaskAll, land = UIInterfaceOrientationMaskLandscape,
        upright = UIInterfaceOrientationMaskPortrait | UIInterfaceOrientationMaskPortraitUpsideDown;
    XCTAssertEqual(dm_rotation_mask(NULL, all), all);
    XCTAssertEqual(dm_rotation_mask("auto", land), land, @"auto keeps the device's own list");
    XCTAssertEqual(dm_rotation_mask("landscape", all), land);
    XCTAssertEqual(dm_rotation_mask("portrait", land), upright, @"portrait is allowed even where the Info.plist lists only landscape");
    XCTAssertEqual(dm_rotation_mask("sideways", land), land, @"an unknown value is auto");
    XCTAssertEqual(dm_rotation_automatic(land, YES), land | UIInterfaceOrientationMaskPortrait, @"the settings screen before the game may stand upright");
    XCTAssertEqual(dm_rotation_automatic(land, NO), land, @"the game keeps the list");
    XCTAssertEqual(dm_rotation_automatic(all, YES), all);

    UIViewController *root = [self harnessRootViewController];
    XCTAssertNotNil(root);
    [root.view layoutIfNeeded];
    unsetenv("DM_ROTATION");
    BOOL pad = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad;
    XCTAssertEqual(root.supportedInterfaceOrientations, all);
    XCTAssertEqual(front_ios_app_orientations(), pad ? all : land, @"auto: the Info.plist list for this device");
    XCTAssertTrue(dm_setting_live("DM_ROTATION", NULL), @"the in-game menu offers Rotation");
    dm_setting_live("DM_ROTATION", "landscape");
    XCTAssertEqual(root.supportedInterfaceOrientations, land);
    XCTAssertEqual(front_ios_app_orientations(), land);
    dm_setting_live("DM_ROTATION", "portrait");
    XCTAssertEqual(root.supportedInterfaceOrientations, upright);
    XCTAssertEqual(front_ios_app_orientations(), upright);
    dm_setting_live("DM_ROTATION", "auto");
    XCTAssertEqual(root.supportedInterfaceOrientations, all);
    XCTAssertEqual(front_ios_app_orientations(), pad ? all : land);
    unsetenv("DM_ROTATION");
}

- (UIView *)attachedPadForBounds:(CGRect)bounds layout:(DmLayout)layout {
    UIViewController *root = [self harnessRootViewController];
    XCTAssertNotNil(root);
    UIView *pad = [self padForLayout:layout bounds:bounds];
    [root.view addSubview:pad];
    [pad layoutIfNeeded];
    [self addTeardownBlock:^{ [pad removeFromSuperview]; }];
    return pad;
}

- (void)flushMainQueue {
    XCTestExpectation *flushed = [self expectationWithDescription:@"flush main queue"];
    dispatch_async(dispatch_get_main_queue(), ^{ [flushed fulfill]; });
    [self waitForExpectations:@[flushed] timeout:5];
}

- (void)testPhysicalKeyboardMapsMacButtonsSticksShiftRightStickAndIgnoresCommand {
    DuoFakeKeyboard *keyboard = [DuoFakeKeyboard new];
    [self setHarnessKeyboard:keyboard notification:nil object:nil];
    CGRect bounds = CGRectMake(0, 0, 844, 390);
    DmLayout layout = dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);
    UIView *pad = [self attachedPadForBounds:bounds layout:layout];
    CALayer *controls = [self textLayerNamed:@"A" inLayer:pad.layer].superlayer.superlayer;
    XCTAssertNotNil(keyboard.keyboardInput.keyChangedHandler, @"Startup discovers an already-connected physical keyboard");
    XCTAssertEqual(keyboard.handlerQueue, dispatch_get_main_queue());
    XCTAssertFalse(controls.hidden, @"An attached keyboard alone keeps virtual controls visible (iPad keyboard case)");

    // Unmapped keys, modifier-only keys, Command shortcuts, and key releases do not hide virtual controls.
    [keyboard.keyboardInput setKey:GCKeyCodeKeyP pressed:YES];
    [keyboard.keyboardInput setKey:GCKeyCodeKeyP pressed:NO];
    [keyboard.keyboardInput setKey:GCKeyCodeLeftShift pressed:YES];
    [keyboard.keyboardInput setKey:GCKeyCodeLeftShift pressed:NO];
    [keyboard.keyboardInput setKey:GCKeyCodeLeftGUI pressed:YES];
    [keyboard.keyboardInput setKey:GCKeyCodeKeyJ pressed:YES];
    [keyboard.keyboardInput setKey:GCKeyCodeKeyJ pressed:NO];
    [keyboard.keyboardInput setKey:GCKeyCodeLeftGUI pressed:NO];
    XCTAssertFalse(controls.hidden, @"Unmapped keys, modifiers, Command combos, and releases leave virtual controls visible");

    const struct { GCKeyCode code; uint64_t bit; } buttons[] = {
        {GCKeyCodeKeyJ, DM_BTN_A}, {GCKeyCodeKeyK, DM_BTN_B}, {GCKeyCodeKeyU, DM_BTN_X}, {GCKeyCodeKeyI, DM_BTN_Y},
        {GCKeyCodeKeyF, DM_BTN_LS}, {GCKeyCodeKeyG, DM_BTN_RS},
        {GCKeyCodeKeyQ, DM_BTN_L}, {GCKeyCodeKeyE, DM_BTN_R}, {GCKeyCodeKeyZ, DM_BTN_ZL}, {GCKeyCodeKeyC, DM_BTN_ZR},
        {GCKeyCodeReturnOrEnter, DM_BTN_PLUS}, {GCKeyCodeTab, DM_BTN_MINUS},
        {GCKeyCodeLeftArrow, DM_BTN_LEFT}, {GCKeyCodeUpArrow, DM_BTN_UP},
        {GCKeyCodeRightArrow, DM_BTN_RIGHT}, {GCKeyCodeDownArrow, DM_BTN_DOWN},
        {GCKeyCodeOpenBracket, DM_BTN_RSL}, {GCKeyCodeCloseBracket, DM_BTN_RSR},
        {GCKeyCodeSpacebar, DM_BTN_SHAKE},
    };
    for (size_t i = 0; i < sizeof buttons / sizeof *buttons; i++) {
        [keyboard.keyboardInput setKey:buttons[i].code pressed:YES];
        XCTAssertTrue(controls.hidden, @"Mapped key press hides virtual controls");
        XCTAssertEqual(duo_harness_input().buttons, buttons[i].bit);
        [keyboard.keyboardInput setKey:buttons[i].code pressed:NO];
        XCTAssertEqual(duo_harness_input().buttons, 0u);
    }

    // Left stick (WASD), diagonal and opposing cancellation.
    [keyboard.keyboardInput setKey:GCKeyCodeKeyW pressed:YES];
    [keyboard.keyboardInput setKey:GCKeyCodeKeyD pressed:YES];
    DuoHarnessInput input = duo_harness_input();
    XCTAssertEqual(input.lx, DM_STICK_MAX);
    XCTAssertEqual(input.ly, DM_STICK_MAX);
    [keyboard.keyboardInput setKey:GCKeyCodeKeyS pressed:YES];
    XCTAssertEqual(duo_harness_input().ly, 0, @"Opposing W and S cancel on the vertical axis");
    [keyboard.keyboardInput setKey:GCKeyCodeKeyW pressed:NO];
    XCTAssertEqual(duo_harness_input().ly, -DM_STICK_MAX);
    [keyboard.keyboardInput setKey:GCKeyCodeKeyS pressed:NO];
    [keyboard.keyboardInput setKey:GCKeyCodeKeyD pressed:NO];
    XCTAssertEqual(duo_harness_input().lx, 0);
    XCTAssertEqual(duo_harness_input().ly, 0);

    // Shift + arrows drive the right stick and release cleanly even if Shift is released first.
    [keyboard.keyboardInput setKey:GCKeyCodeLeftShift pressed:YES];
    [keyboard.keyboardInput setKey:GCKeyCodeRightArrow pressed:YES];
    [keyboard.keyboardInput setKey:GCKeyCodeUpArrow pressed:YES];
    input = duo_harness_input();
    XCTAssertEqual(input.buttons, 0u);
    XCTAssertEqual(input.rx, DM_STICK_MAX);
    XCTAssertEqual(input.ry, DM_STICK_MAX);
    [keyboard.keyboardInput setKey:GCKeyCodeLeftShift pressed:NO];
    [keyboard.keyboardInput setKey:GCKeyCodeRightArrow pressed:NO];
    [keyboard.keyboardInput setKey:GCKeyCodeUpArrow pressed:NO];
    input = duo_harness_input();
    XCTAssertEqual(input.buttons, 0u);
    XCTAssertEqual(input.rx, 0);
    XCTAssertEqual(input.ry, 0);

    // D-pad arrow pressed without Shift still releases cleanly if Shift is held at release.
    [keyboard.keyboardInput setKey:GCKeyCodeLeftArrow pressed:YES];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_LEFT);
    [keyboard.keyboardInput setKey:GCKeyCodeRightShift pressed:YES];
    [keyboard.keyboardInput setKey:GCKeyCodeLeftArrow pressed:NO];
    [keyboard.keyboardInput setKey:GCKeyCodeRightShift pressed:NO];
    XCTAssertEqual(duo_harness_input().buttons, 0u);
    XCTAssertEqual(duo_harness_input().rx, 0);

    // Command shortcuts are ignored on press while held game keys stay active and still release cleanly.
    [keyboard.keyboardInput setKey:GCKeyCodeKeyW pressed:YES];
    [keyboard.keyboardInput setKey:GCKeyCodeLeftGUI pressed:YES];
    [keyboard.keyboardInput setKey:GCKeyCodeKeyJ pressed:YES];
    input = duo_harness_input();
    XCTAssertEqual(input.buttons, 0u, @"Command+J must not reach the game");
    XCTAssertEqual(input.ly, DM_STICK_MAX, @"Pressing Command does not drop unrelated held movement");
    [keyboard.keyboardInput setKey:GCKeyCodeKeyW pressed:NO];
    XCTAssertEqual(duo_harness_input().ly, 0, @"Releasing a key while Command is held still releases it");
    [keyboard.keyboardInput setKey:GCKeyCodeKeyJ pressed:NO];
    [keyboard.keyboardInput setKey:GCKeyCodeLeftGUI pressed:NO];

    // Unmapped key produces no input.
    [keyboard.keyboardInput setKey:GCKeyCodeKeyP pressed:YES];
    [keyboard.keyboardInput setKey:GCKeyCodeKeyP pressed:NO];
    XCTAssertEqual(duo_harness_input().buttons, 0u);
}

- (void)testPhysicalKeyboardHotplugStaleCallbacksAndVisibilityWithControllers {
    CGRect bounds = CGRectMake(0, 0, 844, 390);
    DmLayout layout = dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);
    UIView *pad = [self attachedPadForBounds:bounds layout:layout];
    [self flushMainQueue];
    CALayer *controls = [self textLayerNamed:@"A" inLayer:pad.layer].superlayer.superlayer;
    CGPoint menu = [self menuCenterInPad:pad], faceY = [self controlCenterNamed:@"Y" inPad:pad];
    XCTAssertFalse(controls.hidden);

    // Hold virtual touch Y, then connect a physical keyboard: controls stay visible and touch Y stays held until a mapped key is pressed.
    DuoFakeTouch *touchY = [self touchAt:faceY time:1];
    [self beginTouches:@[touchY] onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_Y);

    DuoFakeKeyboard *keyboard1 = [DuoFakeKeyboard new];
    [self setHarnessKeyboard:keyboard1 notification:GCKeyboardDidConnectNotification object:keyboard1];
    [pad layoutIfNeeded];
    XCTAssertFalse(controls.hidden, @"Connecting a keyboard alone does not hide virtual controls");
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_Y, @"Connecting a keyboard alone does not drop held virtual controls");

    // First mapped key press hides controls, clears held virtual controls, and keeps the new keyboard input active.
    [keyboard1.keyboardInput setKey:GCKeyCodeKeyW pressed:YES];
    [pad layoutIfNeeded];
    XCTAssertTrue(controls.hidden, @"First mapped key press hides virtual controls");
    XCTAssertEqual(duo_harness_input().buttons, 0u, @"Hiding on key press clears held virtual controls");
    XCTAssertEqual(duo_harness_input().ly, DM_STICK_MAX, @"The key press that hides controls still reaches the game");
    [keyboard1.keyboardInput setKey:GCKeyCodeKeyW pressed:NO];

    // Hit-testing and indirect pointer clicks (Magic Keyboard trackpad) keep controls hidden and route game touches; the menu button stays.
    XCTAssertFalse([self menuButtonInPad:pad].hidden);
    XCTAssertTrue([pad menuTakes:menu]);
    XCTAssertEqual([pad hitTest:faceY withEvent:nil], pad);
    XCTAssertTrue(controls.hidden, @"hitTest alone must not reveal keyboard-hidden controls");
    DuoFakeTouch *pointerTouch = [self touchAt:CGPointMake(CGRectGetMidX(layout.game), CGRectGetMidY(layout.game)) time:2];
    pointerTouch.touchType = UITouchTypeIndirectPointer;
    [self beginTouches:@[pointerTouch] onPad:pad];
    XCTAssertTrue(controls.hidden, @"Indirect pointer clicks must not restore virtual controls");
    XCTAssertEqual(duo_harness_input().touch_count, 1, @"Game touches continue to route while keyboard hides virtual controls");
    [self endTouches:@[pointerTouch] onPad:pad cancelled:NO];

    // Direct touch on face Y brings controls back immediately and counts as pressing Y.
    DuoFakeTouch *wakeY = [self touchAt:faceY time:3];
    [self beginTouches:@[wakeY] onPad:pad];
    [pad layoutIfNeeded];
    XCTAssertFalse(controls.hidden, @"Direct screen touch restores keyboard-hidden controls");
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_Y, @"The waking touch also counts as a normal control press");
    [self endTouches:@[wakeY] onPad:pad cancelled:NO];

    // Hide again on a mapped key press; a direct touch off controls restores controls and routes to the game touch screen.
    [keyboard1.keyboardInput setKey:GCKeyCodeKeyK pressed:YES];
    [keyboard1.keyboardInput setKey:GCKeyCodeKeyK pressed:NO];
    XCTAssertTrue(controls.hidden);
    DuoFakeTouch *gameTouch = [self touchAt:CGPointMake(CGRectGetMidX(layout.game), CGRectGetMidY(layout.game)) time:4];
    [self beginTouches:@[gameTouch] onPad:pad];
    XCTAssertFalse(controls.hidden);
    XCTAssertEqual(duo_harness_input().touch_count, 1);
    [self endTouches:@[gameTouch] onPad:pad cancelled:NO];

    // Hidden again before the controllers come.
    [keyboard1.keyboardInput setKey:GCKeyCodeKeyK pressed:YES];
    [keyboard1.keyboardInput setKey:GCKeyCodeKeyK pressed:NO];
    XCTAssertTrue(controls.hidden);

    // Connect two controllers alongside the keyboard: both stay independent and keyboard still feeds dm_input_set.
    GCController *first = [GCController controllerWithExtendedGamepad];
    GCController *second = [GCController controllerWithExtendedGamepad];
    [self setHarnessControllers:@[first, second] notification:GCControllerDidConnectNotification];
    [self flushMainQueue];
    [keyboard1.keyboardInput setKey:GCKeyCodeKeyU pressed:YES];
    [self deliverSnapshotChangeFor:first button:first.extendedGamepad.buttonB value:1];
    [self deliverSnapshotChangeFor:second button:second.extendedGamepad.buttonA value:1];
    DuoHarnessState state = duo_harness_state();
    XCTAssertEqual(__builtin_popcount(state.connected_players), 2);
    uint32_t secondMask = state.connected_players & ~1u;
    XCTAssertEqual(__builtin_popcount(secondMask), 1);
    int secondSlot = secondMask ? __builtin_ctz(secondMask) : 1;
    XCTAssertEqual(state.input.buttons, DM_BTN_X);
    XCTAssertEqual(state.players[0].buttons, DM_BTN_A);
    XCTAssertEqual(state.players[secondSlot].buttons, DM_BTN_B);

    // Disconnect keyboard while controllers remain: keyboard clears, stale callback ignored, controllers & hidden controls stay intact.
    GCKeyboardValueChangedHandler staleHandler = keyboard1.keyboardInput.keyChangedHandler;
    [self setHarnessKeyboard:nil notification:GCKeyboardDidDisconnectNotification object:keyboard1];
    XCTAssertNil(keyboard1.keyboardInput.keyChangedHandler);
    XCTAssertEqual(duo_harness_input().buttons, 0u);
    XCTAssertTrue(controls.hidden, @"Virtual controls stay hidden while controllers remain connected");
    XCTAssertEqual(duo_harness_state().players[0].buttons, DM_BTN_A);
    XCTAssertEqual(duo_harness_state().players[secondSlot].buttons, DM_BTN_B);
    if (staleHandler) staleHandler((GCKeyboardInput *)keyboard1.keyboardInput, (GCDeviceButtonInput *)[keyboard1.keyboardInput buttonForKeyCode:GCKeyCodeKeyJ], GCKeyCodeKeyJ, YES);
    XCTAssertEqual(duo_harness_input().buttons, 0u, @"Stale callback from a disconnected keyboard is ignored");

    // Reconnect a new keyboard, disconnect both controllers: controls return until a mapped key is pressed on keyboard2.
    DuoFakeKeyboard *keyboard2 = [DuoFakeKeyboard new];
    [self setHarnessKeyboard:keyboard2 notification:GCKeyboardDidConnectNotification object:keyboard2];
    [self setHarnessControllers:@[] notification:GCControllerDidDisconnectNotification];
    [self flushMainQueue];
    [pad layoutIfNeeded];
    XCTAssertFalse(controls.hidden, @"Disconnecting controllers restores controls even while a keyboard remains attached");
    [keyboard2.keyboardInput setKey:GCKeyCodeKeyJ pressed:YES];
    [pad layoutIfNeeded];
    XCTAssertTrue(controls.hidden, @"Pressing a mapped key on the new keyboard hides virtual controls");
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_A);

    // A stale background disconnect notification for keyboard1 must not drop keyboard2.
    XCTestExpectation *staleDisconnect = [self expectationWithDescription:@"background disconnect posted"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:GCKeyboardDidDisconnectNotification object:keyboard1];
        [staleDisconnect fulfill];
    });
    [self waitForExpectations:@[staleDisconnect] timeout:5];
    [self flushMainQueue];
    XCTAssertTrue(controls.hidden, @"Stale disconnect of an older keyboard must not drop the active keyboard");
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_A, @"Stale disconnect must not clear held keys on the active keyboard");
    [keyboard2.keyboardInput setKey:GCKeyCodeKeyK pressed:YES];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_A | DM_BTN_B);

    // Disconnect keyboard2 (neither controller nor keyboard remains): controls return.
    [self setHarnessKeyboard:nil notification:GCKeyboardDidDisconnectNotification object:keyboard2];
    [pad layoutIfNeeded];
    XCTAssertFalse(controls.hidden);
    XCTAssertEqual(duo_harness_input().buttons, 0u);
}

- (void)testPhysicalKeyboardGuardsFocusTextEditingMenuAlertAndControllerPrompt {
    DuoFakeKeyboard *keyboard = [DuoFakeKeyboard new];
    [self setHarnessKeyboard:keyboard notification:nil object:nil];
    CGRect bounds = CGRectMake(0, 0, 844, 390);
    DmLayout layout = dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);
    [self attachedPadForBounds:bounds layout:layout];
    UIViewController *root = [self harnessRootViewController];
    UIWindow *window = root.view.window;
    XCTAssertTrue(window && front_metal_layer());

    // In-game menu open releases and blocks keyboard input.
    [keyboard.keyboardInput setKey:GCKeyCodeKeyJ pressed:YES];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_A);
    dm_gamepad_menu_open(1);
    XCTAssertEqual(duo_harness_input().buttons, 0u);
    [keyboard.keyboardInput setKey:GCKeyCodeKeyK pressed:YES];
    XCTAssertEqual(duo_harness_input().buttons, 0u, @"Keys are blocked while the in-game menu is open");
    [keyboard.keyboardInput setKey:GCKeyCodeKeyK pressed:NO];
    [keyboard.keyboardInput setKey:GCKeyCodeKeyJ pressed:NO];
    dm_gamepad_menu_open(0);
    [self flushMainQueue];

    // Overlapping text fields (Begin A -> Begin B -> End A) keep keyboard blocked until End B.
    UITextField *fieldA = [UITextField new], *fieldB = [UITextField new];
    [keyboard.keyboardInput setKey:GCKeyCodeKeyW pressed:YES];
    XCTAssertEqual(duo_harness_input().ly, DM_STICK_MAX);
    [[NSNotificationCenter defaultCenter] postNotificationName:UITextFieldTextDidBeginEditingNotification object:fieldA];
    XCTAssertEqual(duo_harness_input().ly, 0);
    [[NSNotificationCenter defaultCenter] postNotificationName:UITextFieldTextDidBeginEditingNotification object:fieldB];
    [[NSNotificationCenter defaultCenter] postNotificationName:UITextFieldTextDidEndEditingNotification object:fieldA];
    [keyboard.keyboardInput setKey:GCKeyCodeKeyJ pressed:YES];
    XCTAssertEqual(duo_harness_input().buttons, 0u, @"Ending an earlier text field must not unblock while another is still editing");
    [keyboard.keyboardInput setKey:GCKeyCodeKeyJ pressed:NO];
    [[NSNotificationCenter defaultCenter] postNotificationName:UITextFieldTextDidEndEditingNotification object:fieldB];
    [keyboard.keyboardInput setKey:GCKeyCodeKeyJ pressed:YES];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_A);

    // Resign key window, inactive, and reset release held keyboard state.
    [[NSNotificationCenter defaultCenter] postNotificationName:UIWindowDidResignKeyNotification object:window];
    XCTAssertEqual(duo_harness_input().buttons, 0u);
    [keyboard.keyboardInput setKey:GCKeyCodeKeyJ pressed:YES];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_A);
    dm_gamepad_inactive();
    XCTAssertEqual(duo_harness_input().buttons, 0u);
    [keyboard.keyboardInput setKey:GCKeyCodeKeyJ pressed:YES];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_A);
    dm_gamepad_reset();
    XCTAssertEqual(duo_harness_input().buttons, 0u);
    [self flushMainQueue];

    // Modal presentedViewController blocks keyboard input until dismissed.
    UIViewController *modal = [UIViewController new];
    XCTestExpectation *presented = [self expectationWithDescription:@"modal presented"];
    [root presentViewController:modal animated:NO completion:^{ [presented fulfill]; }];
    [self waitForExpectations:@[presented] timeout:5];
    [keyboard.keyboardInput setKey:GCKeyCodeKeyJ pressed:YES];
    XCTAssertEqual(duo_harness_input().buttons, 0u, @"Keys are blocked while a modal view controller is presented");
    [keyboard.keyboardInput setKey:GCKeyCodeKeyJ pressed:NO];
    XCTestExpectation *dismissed = [self expectationWithDescription:@"modal dismissed"];
    [root dismissViewControllerAnimated:NO completion:^{ [dismissed fulfill]; }];
    [self waitForExpectations:@[dismissed] timeout:5];

    // Controller applet prompt releases held keyboard keys, blocks game input, and lets Escape cancel.
    [keyboard.keyboardInput setKey:GCKeyCodeKeyW pressed:YES];
    XCTAssertEqual(duo_harness_input().ly, DM_STICK_MAX);
    NSUInteger originalSubviews = window.subviews.count;
    XCTestExpectation *closed = [self expectationWithDescription:@"controller prompt closed by keyboard"];
    __block int promptResult = -1;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        promptResult = front_ctrl_support(2, 2);
        [closed fulfill];
    });
    NSPredicate *shown = [NSPredicate predicateWithBlock:^BOOL(UIWindow *candidate, NSDictionary *bindings) {
        (void)bindings; return candidate.subviews.count > originalSubviews;
    }];
    XCTNSPredicateExpectation *open = [[XCTNSPredicateExpectation alloc] initWithPredicate:shown object:window];
    XCTAssertEqual([XCTWaiter waitForExpectations:@[open] timeout:5], XCTWaiterResultCompleted);
    XCTAssertEqual(duo_harness_input().ly, 0, @"Opening the controller prompt releases held keyboard keys");
    [keyboard.keyboardInput setKey:GCKeyCodeKeyJ pressed:YES];
    XCTAssertEqual(duo_harness_input().buttons, 0u, @"Keys do not reach the game while the controller prompt is open");
    [keyboard.keyboardInput setKey:GCKeyCodeKeyJ pressed:NO];
    [keyboard.keyboardInput setKey:GCKeyCodeEscape pressed:YES];
    [self waitForExpectations:@[closed] timeout:5];
    XCTAssertEqual(promptResult, 0, @"Escape cancels the controller prompt");
    [keyboard.keyboardInput setKey:GCKeyCodeEscape pressed:NO];
    [keyboard.keyboardInput setKey:GCKeyCodeKeyW pressed:NO];

    // Controller applet prompt lets Return confirm when minimum players are met, without leaking DM_BTN_PLUS.
    XCTestExpectation *confirmed = [self expectationWithDescription:@"controller prompt confirmed by Return"];
    __block int confirmResult = -1;
    GCController *waitingPad = [GCController controllerWithExtendedGamepad];
    const char *savedJoin = getenv("DM_PAD_PRESS_TO_JOIN");
    NSString *savedJoinCopy = savedJoin ? @(savedJoin) : nil;
    setenv("DM_PAD_PRESS_TO_JOIN", "1", 1);
    UIView *promptPad = [self attachedPadForBounds:bounds layout:layout];
    (void)promptPad;
    if (savedJoinCopy) setenv("DM_PAD_PRESS_TO_JOIN", savedJoinCopy.UTF8String, 1);
    else unsetenv("DM_PAD_PRESS_TO_JOIN");
    [self setHarnessControllers:@[waitingPad] notification:GCControllerDidConnectNotification];
    [self flushMainQueue];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        confirmResult = front_ctrl_support(1, 2);
        [confirmed fulfill];
    });
    XCTNSPredicateExpectation *openConfirm = [[XCTNSPredicateExpectation alloc] initWithPredicate:shown object:window];
    XCTAssertEqual([XCTWaiter waitForExpectations:@[openConfirm] timeout:5], XCTWaiterResultCompleted);
    [keyboard.keyboardInput setKey:GCKeyCodeReturnOrEnter pressed:YES];
    [self waitForExpectations:@[confirmed] timeout:5];
    XCTAssertEqual(confirmResult, 1, @"Return confirms the controller prompt when minimum players are met");
    XCTAssertEqual(duo_harness_input().buttons, 0u, @"Confirming Return must not leak Plus into the game");
    [keyboard.keyboardInput setKey:GCKeyCodeReturnOrEnter pressed:NO];
    [self setHarnessControllers:@[] notification:GCControllerDidDisconnectNotification];
    [self flushMainQueue];

    // Keyboard input works again once prompt is closed, and detaching the pad blocks input.
    [keyboard.keyboardInput setKey:GCKeyCodeKeyJ pressed:YES];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_A);
    [promptPad removeFromSuperview];
    [keyboard.keyboardInput setKey:GCKeyCodeKeyK pressed:YES];
    XCTAssertEqual(duo_harness_input().buttons, 0u, @"Detached pad releases and blocks keyboard input");
}

- (void)testSwapFaceButtonsSwapsPositionsHitsAndPersists {
    CGRect bounds = CGRectMake(0, 0, 844, 390);
    DmLayout layout = dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);
    UIView *pad = [self padForLayout:layout bounds:bounds];
    CGPoint a0 = [self controlCenterNamed:@"A" inPad:pad], b0 = [self controlCenterNamed:@"B" inPad:pad];
    CGPoint x0 = [self controlCenterNamed:@"X" inPad:pad], y0 = [self controlCenterNamed:@"Y" inPad:pad];

    XCTAssertFalse(dm_pad_swap_face());
    dm_pad_set_swap_face(1);
    [pad layoutIfNeeded];
    XCTAssertTrue(dm_pad_swap_face());
    XCTAssertEqualObjects([NSUserDefaults.standardUserDefaults objectForKey:@"DmPadSwapFace"], @YES);
    XCTAssertEqualWithAccuracy([self controlCenterNamed:@"A" inPad:pad].x, b0.x, 0.5);
    XCTAssertEqualWithAccuracy([self controlCenterNamed:@"A" inPad:pad].y, b0.y, 0.5);
    XCTAssertEqualWithAccuracy([self controlCenterNamed:@"B" inPad:pad].x, a0.x, 0.5);
    XCTAssertEqualWithAccuracy([self controlCenterNamed:@"B" inPad:pad].y, a0.y, 0.5);
    XCTAssertEqualWithAccuracy([self controlCenterNamed:@"X" inPad:pad].x, y0.x, 0.5);
    XCTAssertEqualWithAccuracy([self controlCenterNamed:@"Y" inPad:pad].y, x0.y, 0.5);

    // Touching the swapped A (bottom) sends A, and sliding to swapped B (right) switches cleanly to B.
    DuoFakeTouch *t = [self touchAt:b0 time:1];
    [self beginTouches:@[t] onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_A);
    [self moveTouch:t to:a0 onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_B);
    [self endTouches:@[t] onPad:pad cancelled:NO];

    // Reloading a new pad preserves the swapped state (and separated multi-button slide still works swapped); toggling off removes the saved key.
    CGRect portrait = CGRectMake(0, 0, 390, 844);
    UIView *reloaded = [self padForLayout:[self separatedLayout:portrait] bounds:portrait];
    XCTAssertTrue(dm_pad_swap_face());
    CGPoint sa = [self controlCenterNamed:@"A" inPad:reloaded], sb = [self controlCenterNamed:@"B" inPad:reloaded];
    XCTAssertGreaterThan(sa.y, sb.y, @"Swapped A stays below B after reload");
    DuoFakeTouch *st = [self touchAt:sa time:2];
    [self beginTouches:@[st] onPad:reloaded];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_A);
    [self moveTouch:st to:CGPointMake((sa.x + sb.x) / 2, (sa.y + sb.y) / 2) onPad:reloaded];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_A | DM_BTN_B);
    [self endTouches:@[st] onPad:reloaded cancelled:NO];
    dm_pad_set_swap_face(0);
    XCTAssertNil([NSUserDefaults.standardUserDefaults objectForKey:@"DmPadSwapFace"]);
}

- (void)testShowAndHideLeftStickDpadAndRightStickPerLayout {
    [self addTeardownBlock:^{ dm_pad_reset_layout(); }];
    CGRect bounds = CGRectMake(0, 0, 844, 390);
    DmLayout layout = dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);
    UIView *pad = [self padForLayout:layout bounds:bounds];
    CGRect stickRing = [self largestShapePathBoundsInLayer:pad.layer];
    CGPoint stickCenter = CGPointMake(CGRectGetMidX(stickRing), CGRectGetMidY(stickRing));
    CGRect pairedDpad = [self dpadBoundsInPad:pad];

    // The 3D layout starts with the left stick, the D-pad and the right stick on.
    XCTAssertTrue(dm_pad_control_shown(0) && dm_pad_control_shown(1) && dm_pad_control_shown(2));
    XCTAssertFalse(dm_pad_control_shown(3) || dm_pad_control_shown(-1), @"There are three such controls");

    // Hiding the left stick moves the D-pad, at its own size, to the stick's place, and stops stick hits.
    dm_pad_set_control_shown(0, 0);
    [pad layoutIfNeeded];
    XCTAssertFalse(dm_pad_control_shown(0));
    CGRect soloDpad = [self dpadBoundsInPad:pad];
    XCTAssertEqualWithAccuracy(CGRectGetMidX(soloDpad), stickCenter.x, 1.0, @"The D-pad alone takes the left stick's place");
    XCTAssertEqualWithAccuracy(CGRectGetMidY(soloDpad), stickCenter.y, 1.0);
    XCTAssertEqualWithAccuracy(soloDpad.size.width, pairedDpad.size.width, 0.01);
    DuoFakeTouch *dpadRight = [self touchAt:CGPointMake(stickCenter.x + soloDpad.size.width * 0.35, stickCenter.y) time:1];
    [self beginTouches:@[dpadRight] onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_RIGHT);
    XCTAssertEqual(duo_harness_input().lx, 0, @"Hidden left stick must not produce stick deflection");
    [self endTouches:@[dpadRight] onPad:pad cancelled:NO];

    // Hiding the D-pad too leaves the corner free so touches pass to the game touch screen.
    dm_pad_set_control_shown(1, 0);
    [pad layoutIfNeeded];
    DuoFakeTouch *cornerTouch = [self touchAt:stickCenter time:2];
    [self beginTouches:@[cornerTouch] onPad:pad];
    XCTAssertEqual(duo_harness_input().buttons, 0u);
    XCTAssertEqual(duo_harness_input().touch_count, 1, @"Hidden left controls pass touches through to the game");
    [self endTouches:@[cornerTouch] onPad:pad cancelled:NO];
    dm_pad_set_control_shown(0, 1);
    dm_pad_set_control_shown(1, 1);
    [pad layoutIfNeeded];
    XCTAssertTrue(DuoRectsMatch([self dpadBoundsInPad:pad], pairedDpad), @"The D-pad goes back beside the left stick");
    XCTAssertNil([NSUserDefaults.standardUserDefaults objectForKey:@"DmPadShow"], @"Nothing is saved for the layout's own choice");

    // Hiding the right stick lets right-third swipes reach the game touch screen instead of rx/ry.
    CGPoint rightSwipe = CGPointMake(bounds.size.width * 0.75, bounds.size.height * 0.45);
    DuoFakeTouch *rs = [self touchAt:rightSwipe time:3];
    [self beginTouches:@[rs] onPad:pad];
    [self moveTouch:rs to:CGPointMake(rightSwipe.x + 40, rightSwipe.y) onPad:pad];
    XCTAssertGreaterThan(duo_harness_input().rx, 0);
    [self endTouches:@[rs] onPad:pad cancelled:NO];
    dm_pad_set_control_shown(2, 0);
    DuoFakeTouch *gameRight = [self touchAt:rightSwipe time:4];
    [self beginTouches:@[gameRight] onPad:pad];
    [self moveTouch:gameRight to:CGPointMake(rightSwipe.x + 40, rightSwipe.y) onPad:pad];
    XCTAssertEqual(duo_harness_input().rx, 0, @"A hidden right stick must not claim right-third swipes");
    XCTAssertEqual(duo_harness_input().touch_count, 1);
    [self endTouches:@[gameRight] onPad:pad cancelled:NO];

    // Each layout keeps its own choice: the 2D one starts with the left stick alone, and the next start has both.
    dm_pad_set_layout(0);
    XCTAssertTrue(dm_pad_control_shown(0) && !dm_pad_control_shown(1) && !dm_pad_control_shown(2));
    dm_pad_set_control_shown(1, 1);
    dm_pad_set_layout(1);
    XCTAssertTrue(dm_pad_control_shown(0) && dm_pad_control_shown(1) && !dm_pad_control_shown(2));
    XCTAssertEqualObjects([NSUserDefaults.standardUserDefaults arrayForKey:@"DmPadShow"], (@[@0, @1, @0, @0, @0, @2]));
    UIView *reopened = [self padForLayout:layout bounds:bounds];
    XCTAssertFalse(dm_pad_control_shown(2));
    dm_pad_set_layout(0);
    XCTAssertTrue(dm_pad_control_shown(1));
    dm_pad_set_layout(1);
    (void)reopened;

    // Portrait: the D-pad alone is centred on the left thumb anchor.
    CGRect portrait = CGRectMake(0, 0, 390, 844);
    DmLayout sep = [self portraitControlLayoutForBounds:portrait insets:UIEdgeInsetsMake(59, 0, 34, 0) division:CGRectNull];
    dm_pad_set_control_shown(0, 0);
    UIView *portraitPad = [self padForLayout:sep bounds:portrait];
    CGFloat pu = MIN(MIN(sep.controls.size.height / 430.0, sep.controls.size.width / 700.0), 1.3);
    CGPoint leftAnchor = CGPointMake(CGRectGetMinX(sep.controls) + 0.28 * sep.controls.size.width,
                                     CGRectGetMinY(sep.controls) + 0.58 * sep.controls.size.height);
    CGRect portraitDpad = [self dpadBoundsInPad:portraitPad];
    XCTAssertEqualWithAccuracy(CGRectGetMidX(portraitDpad), leftAnchor.x, 1.0);
    XCTAssertEqualWithAccuracy(CGRectGetMidY(portraitDpad), leftAnchor.y, 1.0);
    DuoFakeTouch *pUp = [self touchAt:CGPointMake(leftAnchor.x, leftAnchor.y - 30 * pu) time:6];
    [self beginTouches:@[pUp] onPad:portraitPad];
    XCTAssertEqual(duo_harness_input().buttons, DM_BTN_UP);
    [self endTouches:@[pUp] onPad:portraitPad cancelled:NO];
}

- (void)testControlsScaleOpacityAndResetContract {
    [self addTeardownBlock:^{ dm_pad_reset_layout(); }];
    CGRect bounds = CGRectMake(0, 0, 844, 390);
    DmLayout layout = dm_layout(bounds, UIEdgeInsetsZero, NO, CGRectNull, DM_PICTURE_16_9);
    UIView *pad = [self attachedPadForBounds:bounds layout:layout];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    CGFloat baseWidth = [self controlPathBoundsNamed:@"A" inPad:pad].size.width;
    CALayer *controls = [self textLayerNamed:@"A" inLayer:pad.layer].superlayer.superlayer;

    // Size: 70 to 130 %, at once; a value outside is brought to the nearest end.
    dm_pad_set_scale(1.2f);
    [pad layoutIfNeeded];
    XCTAssertEqualWithAccuracy(dm_pad_scale(), 1.2, 0.001);
    XCTAssertEqualWithAccuracy([self controlPathBoundsNamed:@"A" inPad:pad].size.width, baseWidth * 1.2, 0.1);
    dm_pad_set_scale(0.8f);
    [pad layoutIfNeeded];
    XCTAssertEqualWithAccuracy([self controlPathBoundsNamed:@"A" inPad:pad].size.width, baseWidth * 0.8, 0.1);
    dm_pad_set_scale(9); XCTAssertEqualWithAccuracy(dm_pad_scale(), 1.3, 0.001);
    dm_pad_set_scale(0); XCTAssertEqualWithAccuracy(dm_pad_scale(), 0.7, 0.001);
    dm_pad_set_scale(NAN); XCTAssertEqual(dm_pad_scale(), 1);

    // Opacity: 20 to 100 % on every control with no off-screen pass; the menu button keeps at least 40 %.
    dm_pad_set_opacity(0.5f);
    XCTAssertEqual(dm_pad_opacity(), 0.5f);
    XCTAssertEqual(controls.opacity, 0.5f);
    XCTAssertFalse(controls.allowsGroupOpacity);
    XCTAssertEqual([self menuButtonInPad:pad].opacity, 0.5f);
    dm_pad_set_opacity(0);
    XCTAssertEqualWithAccuracy(controls.opacity, 0.2, 0.001);
    XCTAssertEqualWithAccuracy([self menuButtonInPad:pad].opacity, 0.4, 0.001);
    dm_pad_set_opacity(7); XCTAssertEqual(dm_pad_opacity(), 1);

    // A keyboard hides the controls at its first mapped key, not by being attached; a finger or its disconnection brings them back.
    DuoFakeKeyboard *kbd = [DuoFakeKeyboard new];
    [self setHarnessKeyboard:kbd notification:GCKeyboardDidConnectNotification object:kbd];
    XCTAssertFalse(controls.hidden);
    [kbd.keyboardInput setKey:GCKeyCodeKeyJ pressed:YES];
    [kbd.keyboardInput setKey:GCKeyCodeKeyJ pressed:NO];
    XCTAssertTrue(controls.hidden);
    DuoFakeTouch *wake = [self touchAt:CGPointMake(CGRectGetMidX(layout.game), CGRectGetMidY(layout.game)) time:10];
    [self beginTouches:@[wake] onPad:pad];
    [self endTouches:@[wake] onPad:pad cancelled:NO];
    XCTAssertFalse(controls.hidden);
    [kbd.keyboardInput setKey:GCKeyCodeKeyJ pressed:YES];
    [kbd.keyboardInput setKey:GCKeyCodeKeyJ pressed:NO];
    XCTAssertTrue(controls.hidden);
    [self setHarnessKeyboard:nil notification:GCKeyboardDidDisconnectNotification object:kbd];
    XCTAssertFalse(controls.hidden);

    // The next start has the saved values; Reset clears every one of them.
    dm_pad_set_scale(0.8f); dm_pad_set_opacity(0.5f); dm_pad_set_swap_face(1); dm_pad_set_control_shown(0, 0); dm_pad_set_visible(0);
    UIView *saved = [self padForLayout:layout bounds:bounds];
    XCTAssertEqualWithAccuracy(dm_pad_scale(), 0.8, 0.001);
    XCTAssertEqual(dm_pad_opacity(), 0.5f);
    XCTAssertTrue(dm_pad_swap_face() && !dm_pad_control_shown(0) && !dm_pad_visible());
    dm_pad_reset_layout();
    [saved layoutIfNeeded];
    XCTAssertEqual(dm_pad_scale(), 1);
    XCTAssertEqual(dm_pad_opacity(), 1);
    XCTAssertTrue(!dm_pad_swap_face() && dm_pad_control_shown(0) && dm_pad_visible());
    XCTAssertEqualWithAccuracy([self controlPathBoundsNamed:@"A" inPad:saved].size.width, baseWidth, 0.1);
    for (NSString *k in @[@"DmPadSwapFace", @"DmPadShow", @"DmPadScale", @"DmPadOpacity", @"DmPadHidden"]) XCTAssertNil([defaults objectForKey:k]);

    // Malformed saved values are ignored.
    [defaults setObject:@120 forKey:@"DmPadScale"];
    [defaults setObject:@(75.5) forKey:@"DmPadOpacity"];
    for (NSArray *bad in @[@[@1, @9, @0, @1], @[@0, @0, @0, @2, @9, @0], @[@0, @0, @0, @2, @YES, @0], @[@0, @0, @0, @2, @"2", @0]]) {
        [defaults setObject:bad forKey:@"DmPadShow"];
        UIView *clean = [self padForLayout:layout bounds:bounds];
        XCTAssertNotNil(clean);
        XCTAssertEqual(dm_pad_scale(), 1);
        XCTAssertEqual(dm_pad_opacity(), 1);
        XCTAssertTrue(dm_pad_control_shown(0) && dm_pad_control_shown(1) && dm_pad_control_shown(2), @"%@", bad);
    }
}

static void *duo_invoke_exit_done(void *arg) {
    void (*cb)(void) = (void (*)(void))arg;
    cb();
    return NULL;
}

- (BOOL)waitUntil:(NSTimeInterval)timeout condition:(BOOL (^)(void))cond {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (!cond()) {
        if ([limit timeIntervalSinceNow] <= 0) return NO;
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    }
    return YES;
}

- (void)testInGameQuitHonorsExitLockAndTimeout {
    UIViewController *root = [self harnessRootViewController];
    XCTAssertNotNil(root);
    [root.view layoutIfNeeded];
    @try {
        // 1. Unlocked game: front_ios_quit flushes cloud saves and shuts down at once; duplicate calls are ignored.
        duo_harness_quit_reset(0);
        front_ios_quit_reset_for_test(500ull * NSEC_PER_MSEC);
        front_ios_quit();
        front_ios_quit();
        XCTAssertTrue([self waitUntil:2.0 condition:^BOOL { return duo_harness_shutdown_count() == 1; }]);
        XCTAssertEqual(duo_harness_exit_request_count(), 1);
        XCTAssertEqual(duo_harness_save_sync_flush_count(), 1);
        XCTAssertEqual(duo_harness_shutdown_after_flush(), 1);
        XCTAssertEqualObjects(@(duo_harness_shutdown_reason()), @"in-game quit");

        // 2. Locked game: shutdown waits until the guest's LeaveExitRequestHandlingSection callback runs,
        // and the fallback timeout never triggers a second shutdown afterwards.
        duo_harness_quit_reset(1);
        front_ios_quit_reset_for_test(200ull * NSEC_PER_MSEC);
        front_ios_quit();
        XCTAssertEqual(duo_harness_exit_request_count(), 1);
        XCTAssertEqual(duo_harness_shutdown_count(), 0);
        void (*done)(void) = duo_harness_exit_done_cb();
        XCTAssertTrue(done != NULL);
        pthread_t th;
        XCTAssertEqual(pthread_create(&th, NULL, duo_invoke_exit_done, (void *)done), 0);
        pthread_detach(th);
        XCTAssertTrue([self waitUntil:2.0 condition:^BOOL { return duo_harness_shutdown_count() == 1; }]);
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
        XCTAssertEqual(duo_harness_shutdown_count(), 1);
        XCTAssertEqual(duo_harness_save_sync_flush_count(), 1);
        XCTAssertEqual(duo_harness_shutdown_after_flush(), 1);

        // 3. Locked game that never unlocks: timeout forces flush + shutdown once.
        duo_harness_quit_reset(1);
        front_ios_quit_reset_for_test(120ull * NSEC_PER_MSEC);
        front_ios_quit();
        XCTAssertEqual(duo_harness_shutdown_count(), 0);
        XCTAssertTrue([self waitUntil:2.0 condition:^BOOL { return duo_harness_shutdown_count() == 1; }]);
        XCTAssertEqual(duo_harness_save_sync_flush_count(), 1);
        XCTAssertEqual(duo_harness_shutdown_after_flush(), 1);
        XCTAssertEqualObjects(@(duo_harness_shutdown_reason()), @"in-game quit");
    } @finally {
        front_ios_quit_reset_for_test(0);
        duo_harness_quit_reset(0);
    }
}

@end
