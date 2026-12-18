#import <AVFAudio/AVFAudio.h>

NS_ASSUME_NONNULL_BEGIN
// An input route can disappear between validation and installation. Keep the
// throwing Objective-C calls and their exception handlers in the same language.
AVAudioFormat * _Nullable OVFInputFormat(AVAudioEngine *engine);
BOOL OVFStartMicrophone(AVAudioEngine *engine, AVAudioFormat *expected,
                        AVAudioFrameCount frames, AVAudioNodeTapBlock block);
void OVFStopMicrophone(AVAudioEngine *engine);
NS_ASSUME_NONNULL_END
