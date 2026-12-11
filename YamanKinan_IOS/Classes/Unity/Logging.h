#pragma once

#import <Foundation/Foundation.h>

// Log severity for trampolineLog. Values match Unity's UnityLogType / NativeKernel LogType.
typedef NS_ENUM(NSInteger, UnityTrampolineLogType)
{
    UnityTrampolineLogTypeError     = 0,
    UnityTrampolineLogTypeWarning   = 2,
    UnityTrampolineLogTypeLog       = 3,
    UnityTrampolineLogTypeException = 4,
};

#ifdef __cplusplus
extern "C"
{
#endif

void UnitySetupDefaultLogHandler(void);

// Routes into Unity's engine log via the UnityTrampolineLog engine entry point (-> DebugStringToFile) -- the
// same channel as Debug.Log: the device/Xcode console AND the player-connection log the integration-test
// harness reads.
void trampolineLog(UnityTrampolineLogType type, const char* message);

#ifdef __cplusplus
}
#endif
