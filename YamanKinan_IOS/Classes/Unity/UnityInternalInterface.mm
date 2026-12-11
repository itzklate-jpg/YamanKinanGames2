#include <UnityRuntime/UnityInternalInterface.h>

#include <cmath>

// These helpers that are wrappers on top of other functions
// could be inline in header, but swift does not support that well and leads to linker errors

extern "C" {

void UnityPause(int pause)
{
    UnitySetPlayerPause(pause ? kUnityPauseModePause : kUnityPauseModeResume);
}

// Raw native pixel scale of the main screen. Lives here as it is shared by both trampolines for the UnityDeviceDPI() calls
float UnityMainScreenNativeScale(void)
{
#if PLATFORM_VISIONOS
    return 0.0f;
#else
    NSCAssert(NSThread.isMainThread, @"UnityMainScreenNativeScale must be called on the main thread ([UIScreen mainScreen] is UIKit)");
    const float scale = [UIScreen mainScreen].nativeScale;
    return (std::isnan(scale) || scale == 0) ? 0.0f : scale;
#endif
}

}
