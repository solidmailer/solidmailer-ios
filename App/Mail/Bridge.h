#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
typedef void (^SMResult)(NSDictionary<NSString *, id> * _Nullable value, NSInteger error);
@interface SMMail : NSObject
+ (NSArray<NSData *> *)serviceRecords:(NSString *)name NS_SWIFT_NAME(serviceRecords(_:));
+ (NSDictionary<NSString *, id> *)parse:(NSData *)data;
+ (nullable NSData *)encode:(NSDictionary<NSString *, id> *)message;
+ (void)performMail:(NSString *)action
            account:(NSDictionary<NSString *, id> *)account
               args:(NSDictionary<NSString *, id> *)args
             finish:(SMResult)finish NS_SWIFT_NAME(run(_:account:args:finish:));
@end
NS_ASSUME_NONNULL_END
