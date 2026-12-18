#import "MicrophoneFixture.h"
#include <assert.h>

// A duck-typed engine exercises the real ObjC calls without opening a device.
@interface TestGraph : NSObject
@property MicFailure failure;
@property BOOL installed;
@end

static int installs, removals, stops;
int TestInstalls(void) { return installs; }
int TestRemovals(void) { return removals; }
int TestStops(void) { return stops; }
AVAudioEngine *TestMicrophone(MicFailure failure) {
    TestGraph *graph = [TestGraph new];
    graph.failure = failure;
    return (AVAudioEngine *)graph;
}

@implementation TestGraph
- (id)inputNode { return self; }
- (AVAudioFormat *)inputFormatForBus:(AVAudioNodeBus)bus {
    if (_failure == MicFailureMissing) return nil;
    return [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:1];
}
- (AVAudioFormat *)outputFormatForBus:(AVAudioNodeBus)bus {
    double rate = _failure == MicFailureChanged && _installed ? 44100 : 48000;
    return [[AVAudioFormat alloc] initStandardFormatWithSampleRate:rate channels:1];
}
- (void)installTapOnBus:(AVAudioNodeBus)bus bufferSize:(AVAudioFrameCount)frames
                 format:(AVAudioFormat *)format block:(AVAudioNodeTapBlock)block {
    assert(!_installed && !format && bus == 0);
    installs++;
    if (_failure == MicFailureInstall)
        [NSException raise:NSInvalidArgumentException format:@"Simulated AVFAudio tap exception"];
    _installed = YES;
}
- (void)prepare {
    if (_failure == MicFailurePrepare) [NSException raise:NSInternalInconsistencyException format:@"prepare"];
}
- (BOOL)startAndReturnError:(NSError **)error { return _failure != MicFailureStart; }
- (void)removeTapOnBus:(AVAudioNodeBus)bus {
    assert(_installed);
    removals++;
    if (_failure == MicFailureRemove) [NSException raise:NSInternalInconsistencyException format:@"remove"];
    _installed = NO;
}
- (void)stop { stops++; }
@end
