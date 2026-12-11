#pragma once

#include <assert.h>
#include <stdint.h>
#include <stdarg.h>

#include <CoreFoundation/CoreFoundation.h>

#include "UnityInternalInterface.h"
#include "UnityInternalGraphicsInterface.h"

#include "UnityForwardDecls.h"
#include "UnityRendering.h"

#ifdef __OBJC__
#import "Foundation/Foundation.h"
#endif


//
// these are functions referenced in trampoline and implemented in unity player lib
//

#ifdef __cplusplus
extern "C" {
#endif


typedef enum ScreenOrientation
{
    orientationUnknown,

    portrait,
    portraitUpsideDown,
    landscapeLeft,
    landscapeRight,

    orientationCount,
}
ScreenOrientation;

typedef enum
{
    kUnityOrientationRequested = 1,
    kUnityShouldAutorotate = 1 << 1,
    kUnityAutorotationChanged = 1 << 2,
    kUnityAllowedOrientationChanged = 1 << 3,
} UnityOrientationRequestFlags;

typedef enum
{
    PortraitMask = 1 << portrait,
    PortraitUpsideDownMask = 1 << portraitUpsideDown,
    LandscapeLeftMask = 1 << landscapeLeft,
    LandscapeRightMask = 1 << landscapeRight,
} ScreenOrientationMask;

typedef struct UnityOrientationOptions
{
#ifdef __cplusplus
    bool HasFlag(UnityOrientationRequestFlags flag) const
    {
        return flags & flag;
    }

    bool OrientationRequested() const
    {
        return HasFlag(kUnityOrientationRequested);
    }

    bool ShouldAutorotate() const
    {
        return HasFlag(kUnityShouldAutorotate);
    }

    bool AutorotationChanged() const
    {
        return HasFlag(kUnityAutorotationChanged);
    }

    bool AllowedOrientationsChanged() const
    {
        return HasFlag(kUnityAllowedOrientationChanged);
    }

    bool AreOrientationsEnabled(ScreenOrientationMask mask) const
    {
        if (!HasFlag(kUnityShouldAutorotate))
            return false;
        return mask == (allowedOrientations & mask);
    }

    ScreenOrientation GetScreenOrientation() const
    {
        assert(ShouldAutorotate() == false);
        return (ScreenOrientation)allowedOrientations;
    }
private:
#endif
    unsigned flags;
    unsigned allowedOrientations;
} UnityOrientationOptions;

UnityOrientationOptions UnityGetOrientationOptions();

int     UnityUseAnimatedAutorotation(void) __attribute__((deprecated("Not supported by iOS since version 16")));

// profiler

void*   UnityCreateProfilerCounter(const char*);
void    UnityDestroyProfilerCounter(void*);
void    UnityStartProfilerCounter(void*);
void    UnityEndProfilerCounter(void*);

#ifdef __cplusplus
} // extern "C"
#endif


//
// these are functions referenced and implemented in trampoline
//

#ifdef __cplusplus
extern "C" {
#endif

// UnityAppController.mm
UnityView*              UnityGetUnityView(void);
UIWindow*               UnityGetMainWindow(void) __attribute__((deprecated("Use Objective-C object directly", "UnityAppController.mainDisplay.window")));
enum ScreenOrientation  UnityCurrentOrientation(void);

// Unity/DisplayManager.mm
#if !PLATFORM_VISIONOS
float                   UnityScreenScaleFactor(UIScreen* screen);
#endif

// DeviceInfo.cpp
bool UnityDeviceHasCutout(void);
CGSize UnityGetCutoutToScreenRatio();

#ifdef __cplusplus
} // extern "C"
#endif


//
// these are functions referenced in unity player lib and implemented in trampoline
//

#ifdef __cplusplus
extern "C" {
#endif

// UnityAppController+Rendering.mm
int             UnitySelectedRenderingAPI(void);

NSBundle*           UnityGetMetalBundle(void);

// deprecated, soon to be removed
MTLCommandQueueRef  UnityGetMetalDrawableCommandQueue(void);


// Unity/Filesystem.mm
void            UnitySetDataBundleDirWithBundleId(const char * bundleId);

// Unity/FullScreenVideoPlayer.mm
void            TryResumeFullScreenVideo(void); // used internally by UnityAppController

#ifdef __cplusplus
} // extern "C"
#endif


#ifdef __OBJC__
// This is basically a wrapper for [NSString UTF8String] with additional strdup.
//
// Apparently multiple calls on UTF8String will leak memory (NSData objects) that are collected
// only when @autoreleasepool is exited. This function serves as documentation for this and as a
// handy wrapper.
inline char* AllocCString(NSString* value)
{
    if (value == nil)
        return 0;

    const char* str = [value UTF8String];
    return str ? strdup(str) : 0;
}

#endif
