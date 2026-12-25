// A game as a module of AetherNX Companion (docs/companion.md, Games inside the Companion): the same sources as the game's own app, linked as a
// dynamic library that the Companion loads and starts inside itself. DM_GAME_MODULE=YES (dm/ios/tools/build_ipa.sh) builds it.
#pragma once
#ifdef __OBJC__
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
// The game's folder: saves, log, game files. The app's Documents, or in the Companion the folder it gave the game. main.m
NSString *dm_documents(void);
NS_ASSUME_NONNULL_END
#endif

// What the module exports for the Companion (companion/Sources/App/Player), looked up with dlsym. Raised when a signature or its meaning changes:
// the Companion refuses a module of another version and asks for the game to be prepared again.
#define DM_MODULE_VERSION 1
//   extern const int dm_module_version;
//   int dm_module_start(const char *documents, int play);   on the main thread, once, and again after each on_leave. play: start the game at once, as aethernx-<title ID>://play does; 0 shows the
//                                                           game's settings first. 0 when the game cannot start: the root view then says why
//   void *dm_module_root(void);                             the game's view controller, retained; a new one after each start
//   void dm_module_on_leave(void (*left)(void));            optional (a module before AetherNX 2.6.0 has none): called on the main thread when the player goes back to the
//                                                           Companion from the game's settings, before the game started. Set before dm_module_start; without it no way back shows
//   unsigned long dm_module_orientations(void);             the UIInterfaceOrientationMask the game allows now, for the app delegate
