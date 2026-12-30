// The meeting's video, in a native view laid exactly over the room Blood leaves for it.
//
// The sound is the clock. The helper plays it in another process and reports where it is about ten times a
// second, so this muted player only follows: it runs by itself between reports and is corrected when it drifts.
#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <math.h>

/// How far the picture may be from the sound, in seconds, before it is worth a visible jump.
static const double DRIFT = 0.3;

@interface MinutesVideoView : NSView
@end

@implementation MinutesVideoView {
    NSString *_path;
    AVPlayer *_player;
    // The last report, and when it came in on the host clock.
    int64_t _at;
    double _base;
    double _heard;
    bool _playing;
    double _rate;
    // Where the picture was last put while at rest, so it is not sought again.
    double _still;
    bool _seeking;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    self.wantsLayer = YES;
    // AppKit turns the layer's own masking off otherwise, and the corners with it.
    self.clipsToBounds = YES;
    // During a live resize Blood's last frame stays pinned to the top left, so this does too.
    self.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;
    return self;
}

- (CALayer *)makeBackingLayer {
    AVPlayerLayer *layer = [AVPlayerLayer layer];
    layer.videoGravity = AVLayerVideoGravityResizeAspect;
    layer.backgroundColor = NSColor.blackColor.CGColor;
    return layer;
}

/// Clicks belong to the window underneath.
- (NSView *)hitTest:(NSPoint)point {
    (void)point;
    return nil;
}

- (void)open:(NSString *)path {
    if ([path isEqualToString:_path]) return;
    [_player.currentItem removeObserver:self forKeyPath:@"status"];
    _path = [path copy];
    _at = -1;
    _still = NAN;
    _seeking = false;
    _player = [AVPlayer playerWithURL:[NSURL fileURLWithPath:path]];
    _player.muted = YES;
    _player.actionAtItemEnd = AVPlayerActionAtItemEndPause;
    // Waiting for a buffer would cost sync, and the file is right here.
    _player.automaticallyWaitsToMinimizeStalling = NO;
    [_player.currentItem addObserver:self forKeyPath:@"status" options:0 context:NULL];
    ((AVPlayerLayer *)self.layer).player = _player;
}

/// Shows the first picture as soon as there is one, not when the window next has something to say.
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)item change:(NSDictionary *)change context:(void *)context {
    (void)key; (void)change; (void)context;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (item == self->_player.currentItem && !self.hidden) [self follow];
    });
}

- (void)rest {
    if (_player.rate != 0) [_player pause];
}

- (bool)failed {
    return _player.currentItem.status == AVPlayerItemStatusFailed;
}

/// Where the sound is by now, in seconds.
- (double)due {
    return _playing ? _base + _rate * (CACurrentMediaTime() - _heard) : _base;
}

- (void)hear:(int64_t)at playing:(bool)playing rate:(double)rate {
    if (at == _at && playing == _playing && rate == _rate) return;
    // Pausing or changing speed comes before the next report, so it counts from where the sound had got to.
    _base = at == _at ? self.due : (double)at / 1000.0;
    _heard = CACurrentMediaTime();
    _at = at;
    _playing = playing;
    _rate = rate;
}

- (void)follow {
    AVPlayerItem *item = _player.currentItem;
    if (_seeking || item.status != AVPlayerItemStatusReadyToPlay) return;
    double end = CMTimeGetSeconds(item.duration);
    double due = fmin(self.due, end);
    if (!_playing || due >= end) {
        [self rest];
        if (due != _still) { _still = due; [self seek:due]; }
        return;
    }
    _still = NAN;
    if (fabs(CMTimeGetSeconds(item.currentTime) - due) > DRIFT) {
        [self seek:due];
    } else if (_player.rate != (float)_rate) {
        // Starts on the sound's own beat instead of whenever the player gets going.
        [_player setRate:(float)_rate time:CMTimeMakeWithSeconds(due, 1000) atHostTime:CMClockGetTime(CMClockGetHostTimeClock())];
    }
}

/// One at a time: reports that come in meanwhile are caught up with when it lands.
- (void)seek:(double)to {
    _seeking = true;
    AVPlayer *player = _player;
    __weak MinutesVideoView *weak = self;
    [player seekToTime:CMTimeMakeWithSeconds(to, 1000) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero completionHandler:^(BOOL finished) {
        (void)finished;
        dispatch_async(dispatch_get_main_queue(), ^{
            MinutesVideoView *view = weak;
            if (!view || view->_player != player) return;
            view->_seeking = false;
            if (!view.hidden) [view follow];
        });
    }];
}

@end

static MinutesVideoView *video;

/// Blood's window. Panels such as a save dialog are not it.
static NSView *content_view(void) {
    for (NSWindow *window in NSApp.windows) {
        if (![window isKindOfClass:NSPanel.class] && (window.styleMask & NSWindowStyleMaskTitled) && window.contentView.subviews.count > 0) return window.contentView;
    }
    return nil;
}

/// Shows the video at `path` where the sound is, in a box measured in points from the window's top left.
/// Returns false when macOS cannot play the file.
bool minutes_video_show(const uint8_t *path, size_t path_len, uint64_t at_ms, bool playing, float rate, float x, float y, float w, float h, float radius) {
    NSView *root = video.window ? video.superview : content_view();
    NSString *file = [[NSString alloc] initWithBytes:path length:path_len encoding:NSUTF8StringEncoding];
    if (!root || !file) return true;
    if (!video) video = [[MinutesVideoView alloc] initWithFrame:NSZeroRect];
    if (video.superview != root) [root addSubview:video];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    NSRect box = NSMakeRect(x, root.isFlipped ? y : root.bounds.size.height - y - h, w, h);
    video.frame = [root backingAlignedRect:box options:NSAlignAllEdgesNearest];
    video.layer.cornerRadius = radius;
    video.hidden = NO;
    [video open:file];
    [CATransaction commit];
    if (video.failed) return false;
    [video hear:(int64_t)at_ms playing:playing rate:rate];
    [video follow];
    return true;
}

void minutes_video_hide(void) {
    if (!video || video.hidden) return;
    video.hidden = YES;
    [video rest];
}
