#import <AVFAudio/AVFAudio.h>
typedef NS_ENUM(NSInteger, MicFailure) {
    MicFailureNone, MicFailureMissing, MicFailureChanged, MicFailureInstall,
    MicFailurePrepare, MicFailureStart, MicFailureRemove
};
AVAudioEngine * _Nonnull TestMicrophone(MicFailure failure);
int TestInstalls(void);
int TestRemovals(void);
int TestStops(void);
