// The C and Objective-C functions Launcher.swift, InGameMenu.swift, LauncherSettings.swift and DmHostingController.swift call (CloudSaves.h, the in-game menu's view of the front
// end and host in ingame.h, DmRotation.h, save_sync.h's report before Play, the screen's rate). project.yml points SWIFT_OBJC_BRIDGING_HEADER here.
#import "CloudSaves.h"
#import "ingame.h"
#import "DmRotation.h"
#import "GameModule.h"
#include "save_sync.h"
#include <stdbool.h>

bool dm_can_leave(void);   // front_ios.m: AetherNX Companion holds this game, and the settings screen offers the way back to it
void dm_leave(void);       // back to it, on the main thread; the game cannot have started
bool dm_take_play_link(void);   // front_ios.m: the app was opened by aethernx-<title ID>://play and the game has not started yet (taken once)
int front_screen_max_fps(void);   // front.h, front_ios.m: the Frame rate row offers 40 and 120 only on a 120 Hz screen (LauncherSettings.swift offeredOptions)
