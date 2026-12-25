#import "Bridge.h"
@import MailCore2;

@implementation SMMail
+ (NSDictionary *)parse:(NSData *)data {
    MCOMessageParser *message = [MCOMessageParser messageParserWithData:data];
    return @{@"subject": message.header.subject ?: @"", @"text": [message plainTextBodyRendering] ?: @""};
}
@end
