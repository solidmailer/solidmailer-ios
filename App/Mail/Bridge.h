#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface SMMail : NSObject
+ (NSDictionary *)parse:(NSData *)data;
@end
NS_ASSUME_NONNULL_END
