#import "include/MicrophoneSupport.h"
#import <math.h>

AVAudioFormat *OVFInputFormat(AVAudioEngine *engine) {
    @try {
        AVAudioInputNode *input = engine.inputNode;
        AVAudioFormat *hardware = [input inputFormatForBus:0];
        if (!isfinite(hardware.sampleRate) || hardware.sampleRate <= 0 || !hardware.channelCount) return nil;
        AVAudioFormat *output = [input outputFormatForBus:0];
        if (output.sampleRate != hardware.sampleRate || !output.channelCount) return nil;
        return output;
    } @catch (NSException *exception) {
        return nil;
    }
}

void OVFStopMicrophone(AVAudioEngine *engine) {
    // Even a disconnected input must not prevent the engine being stopped.
    @try { [engine.inputNode removeTapOnBus:0]; } @catch (NSException *exception) {}
    @try { [engine stop]; } @catch (NSException *exception) {}
}

BOOL OVFStartMicrophone(AVAudioEngine *engine, AVAudioFormat *expected,
                        AVAudioFrameCount frames, AVAudioNodeTapBlock block) {
    BOOL installed = NO;
    @try {
        if (![expected isEqual:OVFInputFormat(engine)]) return NO;
        // Use the node's native format. Forcing an earlier snapshot back onto
        // the bus during a device change can raise an NSException in AVFAudio.
        [engine.inputNode installTapOnBus:0 bufferSize:frames format:nil block:block];
        installed = YES;
        if ([expected isEqual:OVFInputFormat(engine)]) {
            [engine prepare];
            if ([engine startAndReturnError:nil]) return YES;
        }
    } @catch (NSException *exception) {
        // Never propagate an Objective-C exception into Swift, or log its userInfo.
    }
    if (installed) OVFStopMicrophone(engine);
    return NO; // The caller discards this graph, including any partial tap.
}
