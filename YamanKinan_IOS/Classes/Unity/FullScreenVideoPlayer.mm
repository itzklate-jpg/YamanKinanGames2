#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <AVKit/AVKit.h>
#import <UIKit/UIGestureRecognizerSubclass.h>

#include "UnityAppController.h"
#include "UI/UnityView.h"
#include "UI/UnityViewControllerBase.h"
#include "UI/OrientationSupport.h"
#include "UI/UnityAppController+ViewHandling.h"
#include "Unity/ObjCRuntime.h"
#include "Unity/VideoPlayer.h"
#include "PluginBase/UnityViewControllerListener.h"
#include "Unity/Logging.h"

@interface UICancelGestureRecognizer : UITapGestureRecognizer
@end

@interface AVKitVideoPlayback : NSObject<VideoPlayerDelegate, UIViewControllerTransitioningDelegate, UIGestureRecognizerDelegate>
{
    AVPlayerViewController*     videoViewController;
    VideoPlayer*                videoPlayer;

    UIColor*                    bgColor;
    const NSString*             videoGravity;
    BOOL                        showControls;
    BOOL                        cancelOnTouch;
    BOOL                        shouldRestorePlayback;
    BOOL                        restoreRetryUsed;
}

- (void)onPlayerReady;
- (void)onPlayerDidFinishPlayingVideo;

- (void)audioSessionInterrupted:(NSNotification*)note;
- (void)playerRateDidChange:(NSNotification*)note;
- (void)savePlaybackState;
- (void)restorePlaybackState;
- (void)resume;

+ (void)saveCurrentPlaybackState;
+ (void)restoreCurrentPlaybackState;
+ (BOOL)consumeDeferredEngineResume;

- (id)initAndPlay:(NSURL*)url bgColor:(UIColor*)color showControls:(BOOL)controls videoGravity:(const NSString*)scaling cancelOnTouch:(BOOL)cot;
- (void)actuallyStartTheMovie:(NSURL*)url;
- (void)finish;
@end

static AVKitVideoPlayback*  _AVKitVideoPlayback = nil;

// AVKit keeps playing through resign active, so a movie can end while the user is in the app switcher
// resuming the engine there would run scripts behind their back. "finish" records the need to resume here and
// applicationDidBecomeActive: applies it by calling consumeDeferredEngineResume.
//
// File-static rather than an ivar because -finish clears _AVKitVideoPlayback before the resume is due.
static BOOL _pendingEngineResume = NO;

@implementation AVKitVideoPlayback

#if PLATFORM_IOS || PLATFORM_VISIONOS
static void AVPlayerViewController_SetAllowsPictureInPicturePlayback_OldIOSImpl(id self_, SEL _cmd, BOOL allow) {}
static NSUInteger supportedInterfaceOrientations_DefaultImpl(id self_, SEL _cmd)
{
    return GetAppController().rootViewController.supportedInterfaceOrientations;
}

static bool prefersStatusBarHidden_DefaultImpl(id self_, SEL _cmd)
{
    if (_AVKitVideoPlayback) // video is still playing
        return _AVKitVideoPlayback->videoViewController.showsPlaybackControls ? NO : YES;
    else                    // video has beed stopped
        return GetAppController().rootViewController.prefersStatusBarHidden;
}

#endif

+ (void)initialize
{
    if (self == [AVKitVideoPlayback class])
    {
#if PLATFORM_IOS || PLATFORM_VISIONOS
        class_replaceMethod([AVPlayerViewController class], @selector(supportedInterfaceOrientations), (IMP)&supportedInterfaceOrientations_DefaultImpl, UIViewController_supportedInterfaceOrientations_Enc);
        class_replaceMethod([AVPlayerViewController class], @selector(prefersStatusBarHidden), (IMP)&prefersStatusBarHidden_DefaultImpl, UIViewController_prefersStatusBarHidden_Enc);
#endif
    }
}

- (id)initAndPlay:(NSURL*)url bgColor:(UIColor*)color showControls:(BOOL)controls videoGravity:(const NSString*)scaling cancelOnTouch:(BOOL)cot
{
    if ((self = [super init]))
    {
        UnitySetPlayerPause(kUnityPauseModePause);

        showControls    = controls;
        videoGravity    = scaling;
        bgColor         = color;
        cancelOnTouch   = cot;

        [self performSelector: @selector(actuallyStartTheMovie:) withObject: url afterDelay: 0];
    }
    return self;
}

- (void)dealloc
{
    [self finish];
}

- (void)actuallyStartTheMovie:(NSURL*)url
{
    @autoreleasepool
    {
        videoViewController = [[AVPlayerViewController alloc] init];

        videoViewController.showsPlaybackControls = showControls;
        videoViewController.view.backgroundColor = bgColor;
        videoViewController.videoGravity = (NSString*)videoGravity;
        videoViewController.transitioningDelegate = self;

#if PLATFORM_IOS || PLATFORM_VISIONOS
        videoViewController.allowsPictureInPicturePlayback = NO;
#endif
#if PLATFORM_TVOS
        // In tvOS clicking Menu button while video is playing will exit the app. So when
        // app disables exiting to menu behavior, we need to catch the click and handle it ourselves.
        if (!UnityGetAppleTVRemoteAllowExitToMenu())
        {
            UITapGestureRecognizer *tapRecognizer = [[UITapGestureRecognizer alloc] initWithTarget: self action: @selector(handleRemoteMenuPress:)];
            tapRecognizer.allowedPressTypes = @[@(UIPressTypeMenu)];
            [videoViewController.view addGestureRecognizer: tapRecognizer];
        }
#endif

        if (cancelOnTouch)
        {
            UICancelGestureRecognizer *cancelTouch = [[UICancelGestureRecognizer alloc] initWithTarget: self action: @selector(handleTap:)];
            cancelTouch.delegate = self;
            [videoViewController.view addGestureRecognizer: cancelTouch];
        }

        // Siri or a call interrupts playback, and dismissing it while the app is still inactive - in the
        // app switcher, say - fires no lifecycle callback, so restoreCurrentPlaybackState would not run
        // until the app is foregrounded again. Resume here instead, on the system's own cue.
        [[NSNotificationCenter defaultCenter] addObserver: self selector: @selector(audioSessionInterrupted:)
         name: AVAudioSessionInterruptionNotification object: nil
        ];

        [[NSNotificationCenter defaultCenter] addObserver: self selector: @selector(playerRateDidChange:)
         name: AVPlayerRateDidChangeNotification object: nil
        ];

        videoPlayer = [[VideoPlayer alloc] init];
        videoPlayer.delegate = self;
        [videoPlayer loadVideo: url];
    }
}

#if PLATFORM_TVOS
- (void)handleRemoteMenuPress:(UITapGestureRecognizer*)sender
{
    // Dismiss video only when controls are shown or input can cancel (Hidden mode silently consumes the press)
    if ((showControls || cancelOnTouch) && (sender.state == UIGestureRecognizerStateEnded))
        [self finish];
}
#endif

- (void)handleTap:(UITapGestureRecognizer*)sender
{
    if (cancelOnTouch && (sender.state == UIGestureRecognizerStateEnded))
        [self finish];
}

- (void)onPlayerReady
{
    videoViewController.player = videoPlayer.player;

    CGSize screenSize = GetAppController().rootView.bounds.size;
    BOOL ret = [VideoPlayer CheckScalingModeAspectFill: videoPlayer.videoSize screenSize: screenSize];
    if (ret == YES && [videoViewController.videoGravity isEqualToString: AVLayerVideoGravityResizeAspect] == YES)
    {
        videoViewController.videoGravity = AVLayerVideoGravityResizeAspectFill;
    }

    [videoPlayer playVideoPlayer];
#if PLATFORM_TVOS
    GetAppController().window.rootViewController = videoViewController;
#else
    UIViewController *viewController = [GetAppController() topMostController];
    if ([viewController isEqual: videoViewController] == NO && [videoViewController isBeingPresented] == NO)
        [viewController presentViewController: videoViewController animated: NO completion: nil];
#endif
}

- (void)onPlayerDidFinishPlayingVideo
{
    [self finish];
}

- (void)audioSessionInterrupted:(NSNotification*)note
{
    if ([note.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] != AVAudioSessionInterruptionTypeEnded)
        return;
    if (!([note.userInfo[AVAudioSessionInterruptionOptionKey] unsignedIntegerValue] & AVAudioSessionInterruptionOptionShouldResume))
        return;

    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->shouldRestorePlayback)
            [self->videoPlayer resume];
    });
}

- (void)savePlaybackState
{
    if ([videoPlayer isPlaying])
        shouldRestorePlayback = YES;
}

- (void)restorePlaybackState
{
    if (shouldRestorePlayback)
    {
        shouldRestorePlayback = NO;
        restoreRetryUsed = NO;
        [videoPlayer resume];
    }
}

// Returning to the foreground, the system sometimes pauses playback right after we call resume. That
// stop is the only one reported with no reason (a pause the user makes says SetRateCalled,
// backgrounding and interruptions name theirs too).
- (void)playerRateDidChange:(NSNotification*)note
{
    if (note.userInfo[AVPlayerRateDidChangeReasonKey] != nil)
        return;

    id notePlayer = note.object;

    dispatch_async(dispatch_get_main_queue(), ^{
        if (notePlayer != self->videoPlayer.player)
            return;
        if (self->restoreRetryUsed || self->videoPlayer.player.rate != 0.0f)
            return;
        if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive)
            return;

        self->restoreRetryUsed = YES;
        [self->videoPlayer resume];
    });
}

// Unlike -restorePlaybackState, ignores what the user had set and resumes outright.
// Only the legacy TryResumeFullScreenVideo uses it
- (void)resume
{
    [videoPlayer resume];
}

- (void)onPlayerError:(NSError*)error
{
    trampolineLog(UnityTrampolineLogTypeError, "Error: couldn't load resource from url");
    [self finish];
}

- (id<UIViewControllerAnimatedTransitioning>)animationControllerForDismissedController:(UIViewController *)dismissed
{
    if ([dismissed isEqual: videoViewController] == YES)
    {
        [self finish];
    }

    return nil;
}

- (void)finish
{
    @synchronized(self)
    {
#if PLATFORM_TVOS
        GetAppController().window.rootViewController = GetAppController().rootViewController;
#else
        UIViewController *viewController = [GetAppController() topMostController];
        if ([viewController isEqual: videoViewController] == YES && [viewController isBeingDismissed] == NO)
            [viewController dismissViewControllerAnimated: NO completion: nil];
#endif

        [[NSNotificationCenter defaultCenter] removeObserver: self name: AVAudioSessionInterruptionNotification object: nil];
        [[NSNotificationCenter defaultCenter] removeObserver: self name: AVPlayerRateDidChangeNotification object: nil];

        [videoPlayer unloadPlayer];

        videoPlayer = nil;
        videoViewController = nil;

        _AVKitVideoPlayback = nil;

#if PLATFORM_TVOS
        UnityCancelTouches();
#endif

        if (UnityIsPaused())
        {
            if (GetAppController().didResignActive)
                _pendingEngineResume = YES;
            else
                UnitySetPlayerPause(kUnityPauseModeResume);
        }
    }
}

+ (void)saveCurrentPlaybackState
{
    if (_AVKitVideoPlayback)
        [_AVKitVideoPlayback savePlaybackState];
}

+ (void)restoreCurrentPlaybackState
{
    if (_AVKitVideoPlayback)
        [_AVKitVideoPlayback restorePlaybackState];
}

+ (BOOL)consumeDeferredEngineResume
{
    if (!_pendingEngineResume)
        return NO;

    _pendingEngineResume = NO;

    // A movie started while we were away owns the pause now, so nothing is owed.
    return _AVKitVideoPlayback == nil;
}

@end

@implementation UICancelGestureRecognizer
//instead of having lots of UITapGestureRecognizers with different finger numbers
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
    [self setState: UIGestureRecognizerStateRecognized];
}

@end

extern "C" void UnityPlayFullScreenVideo(const char* path, const float* color, unsigned controls, unsigned scaling)
{
    const BOOL  cancelOnTouch[] = { NO, NO, YES, NO };
    UIColor*    bgColor         = [UIColor colorWithRed: color[0] green: color[1] blue: color[2] alpha: color[3]];

    const bool isURL = ::strstr(path, "://") != 0;
    NSURL* url = nil;
    if (isURL)
    {
        url = [NSURL URLWithString: [NSString stringWithUTF8String: path]];
    }
    else if (path[0] == '/')
    {
        url = [NSURL fileURLWithPath: [NSString stringWithUTF8String: path]];
    }
    else
    {
        NSString* relPath   = [NSString stringWithFormat: @"Data/Raw/%s", path];
        NSString* fullPath  = [[NSString stringWithUTF8String: UnityDataBundleDir()] stringByAppendingPathComponent: relPath];
        url = [NSURL fileURLWithPath: fullPath];
    }

    if (url.isFileURL && ![[NSFileManager defaultManager] fileExistsAtPath: url.path])
    {
        trampolineLog(UnityTrampolineLogTypeError, [[NSString stringWithFormat: @"Error: couldn't open a file at path \"%s\" check if the file is inside StreamingAssets folder", path] UTF8String]);
        return;
    }
    trampolineLog(UnityTrampolineLogTypeLog, "Video starting");

    const BOOL      showControls[]  =   { YES, YES, NO, NO };
    const NSString* videoGravity[]  =
    {
        AVLayerVideoGravityResizeAspectFill,    // ???
        AVLayerVideoGravityResizeAspect,
        AVLayerVideoGravityResizeAspectFill,
        AVLayerVideoGravityResize,
    };

    if (_AVKitVideoPlayback)
        [_AVKitVideoPlayback finish];
    _AVKitVideoPlayback = [[AVKitVideoPlayback alloc] initAndPlay: url bgColor: bgColor
                           showControls: showControls[controls] videoGravity: videoGravity[scaling] cancelOnTouch: cancelOnTouch[controls]];
}

extern "C" void UnityStopFullScreenVideoIfPlaying()
{
    if (_AVKitVideoPlayback)
        [_AVKitVideoPlayback finish];
}

extern "C" int UnityIsFullScreenPlaying()
{
    return _AVKitVideoPlayback ? 1 : 0;
}

// Declared in Unity/UnityInterface.h, so plugins built against earlier versions can still link, with
// the behaviour they were built against. UnityAppController no longer calls it: on become active it
// uses +restoreCurrentPlaybackState, which honours a movie the user had paused themselves.
extern "C" void TryResumeFullScreenVideo()
{
    if (_AVKitVideoPlayback)
        [_AVKitVideoPlayback resume];
}
