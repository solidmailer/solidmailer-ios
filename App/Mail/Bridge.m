#import "Bridge.h"
@import MailCore2;

// The Swift layer owns policy. Keep MailCore objects and their callbacks here.
static NSArray *mailboxes(NSArray<MCOAddress *> *addresses) {
    NSMutableArray *result = [NSMutableArray array];
    for (MCOAddress *a in addresses) if (a.mailbox.length) [result addObject:a.mailbox];
    return result;
}

static NSArray *addresses(NSArray<NSString *> *values) {
    NSMutableArray *result = [NSMutableArray array];
    for (NSString *s in values) [result addObject:[MCOAddress addressWithMailbox:s]];
    return result;
}

static NSDictionary *envelope(MCOMessageHeader *h) {
    return @{@"subject": h.subject ?: @"", @"sender": h.from.displayName ?: @"",
             @"address": h.from.mailbox ?: @"", @"to": mailboxes(h.to), @"cc": mailboxes(h.cc),
             @"replyTo": mailboxes(h.replyTo), @"messageID": h.messageID ?: @"",
             @"references": h.references ?: @[], @"date": h.receivedDate ?: h.date ?: NSDate.distantPast};
}

static NSString *folderRole(MCOIMAPFolder *folder) {
    MCOIMAPFolderFlag flags = folder.flags;
    if ((flags & MCOIMAPFolderFlagInbox) || [folder.path.uppercaseString isEqual:@"INBOX"]) return @"inbox";
    if (flags & MCOIMAPFolderFlagSentMail) return @"sent";
    if (flags & MCOIMAPFolderFlagArchive) return @"archive";
    if (flags & MCOIMAPFolderFlagDrafts) return @"drafts";
    if (flags & MCOIMAPFolderFlagSpam) return @"junk";
    if (flags & MCOIMAPFolderFlagTrash) return @"trash";
    return @"";
}

static NSInteger failure(NSError *error) {
    switch (error.code) {
        case MCOErrorAuthentication: case MCOErrorAuthenticationRequired: return 1;
        case MCOErrorCertificate: case MCOErrorTLSNotAvailable: return 2;
        default: return 3;
    }
}

static void popHeaders(MCOPOPSession *session, NSArray<MCOPOPMessageInfo *> *infos,
                       NSUInteger next, NSUInteger end, NSMutableArray *rows, SMResult done) {
    if (next == end) {
        done(@{@"rows":rows, @"more":@(end < infos.count)}, 0);
        return;
    }
    MCOPOPMessageInfo *info = infos[infos.count - next - 1];
    if (!info.uid.length) { done(nil, 4); return; }
    [[session fetchHeaderOperationWithIndex:info.index] start:^(NSError *error, MCOMessageHeader *header) {
        if (error || !header) { done(nil, failure(error)); return; }
        NSMutableDictionary *row = [envelope(header) mutableCopy];
        [row addEntriesFromDictionary:@{@"id":info.uid, @"size":@(info.size)}];
        [rows addObject:row];
        popHeaders(session, infos, next + 1, end, rows, done);
    }];
}

@implementation SMMail
+ (NSDictionary *)parse:(NSData *)data {
    MCOMessageParser *message = [MCOMessageParser messageParserWithData:data];
    NSMutableDictionary *result = [envelope(message.header) mutableCopy];
    NSMutableArray *attachments = [NSMutableArray array];
    for (MCOAbstractPart *part in message.attachments) {
        if (![part isKindOfClass:MCOAttachment.class]) continue;
        NSData *bytes = ((MCOAttachment *)part).data;
        if (bytes) [attachments addObject:@{@"name":part.filename ?: @"", @"type":part.mimeType ?: @"", @"data":bytes}];
    }
    result[@"attachments"] = attachments;
    result[@"text"] = message.plainTextBodyRendering ?: @"";
    return result;
}

+ (NSData *)encode:(NSDictionary *)message {
    MCOMessageBuilder *builder = [MCOMessageBuilder new];
    builder.header.from = [MCOAddress addressWithDisplayName:message[@"name"] mailbox:message[@"email"]];
    builder.header.to = addresses(message[@"to"]);
    builder.header.cc = addresses(message[@"cc"]);
    // Bcc only goes into the SMTP envelope.
    builder.header.subject = message[@"subject"];
    if ([message[@"parent"] length]) {
        builder.header.inReplyTo = @[message[@"parent"]];
        builder.header.references = message[@"references"];
    }
    builder.textBody = message[@"body"];
    for (NSDictionary *file in message[@"attachments"]) {
        MCOAttachment *part = [MCOAttachment attachmentWithData:file[@"data"] filename:file[@"name"]];
        if ([file[@"type"] length]) part.mimeType = file[@"type"];
        [builder addAttachment:part];
    }
    return builder.data;
}

+ (void)performMail:(NSString *)action account:(NSDictionary *)account args:(NSDictionary *)args finish:(SMResult)finish {
    BOOL outgoing = [action isEqual:@"smtp"] || [action isEqual:@"send"];
    BOOL pop = [account[@"protocol"] isEqual:@"pop"];
    NSString *host = account[@"host"];
    NSString *username = account[@"username"];
    NSString *password = account[@"password"];
    unsigned int port = [account[@"port"] unsignedIntValue];
    MCOConnectionType security = [account[@"startTLS"] boolValue] ? MCOConnectionTypeStartTLS : MCOConnectionTypeTLS;
    if (outgoing) {
        MCOSMTPSession *smtp = [MCOSMTPSession new];
        smtp.hostname = host; smtp.port = port; smtp.username = username; smtp.password = password;
        smtp.connectionType = security; smtp.checkCertificateEnabled = YES; smtp.timeout = 35;
        void (^complete)(NSError *) = ^(NSError *error) {
            (void)smtp;
            finish(error ? nil : @{}, error ? failure(error) : 0);
        };
        if ([action isEqual:@"smtp"]) [[smtp loginOperation] start:complete];
        else [[smtp sendOperationWithData:args[@"data"] from:[MCOAddress addressWithMailbox:args[@"from"]]
                               recipients:addresses(args[@"recipients"])] start:complete];
        return;
    }
    NSUInteger offset = [args[@"offset"] unsignedIntegerValue];
    NSUInteger limit = [args[@"limit"] unsignedIntegerValue];
    NSString *target = args[@"id"];
    if (pop) {
        MCOPOPSession *session = [MCOPOPSession new];
        session.hostname = host; session.port = port; session.username = username; session.password = password;
        session.connectionType = security; session.checkCertificateEnabled = YES; session.timeout = 30;
        if ([action isEqual:@"folders"]) {
            [[session checkAccountOperation] start:^(NSError *e) {
                (void)session;
                finish(e ? nil : @{@"folders":@[@{@"id":@"INBOX",@"role":@"inbox"}]}, e ? failure(e) : 0);
            }];
            return;
        }
        [[session fetchMessagesOperation] start:^(NSError *e, NSArray<MCOPOPMessageInfo *> *infos) {
            if (e) { finish(nil, failure(e)); return; }
            if ([action isEqual:@"page"]) {
                popHeaders(session, infos, MIN(offset, infos.count), MIN(offset+limit, infos.count), [NSMutableArray array], finish);
                return;
            }
            // POP numbers can change after any disconnect. Always resolve the UIDL again.
            for (MCOPOPMessageInfo *info in infos) {
                if (![info.uid isEqual:target]) continue;
                if (info.size > 25*1024*1024) { finish(nil, 5); return; }
                [[session fetchMessageOperationWithIndex:info.index] start:^(NSError *err, NSData *bytes) {
                    (void)session;
                    finish(bytes && !err ? @{@"data":bytes} : nil, err ? failure(err) : 0);
                }];
                return;
            }
            finish(nil, 4);
        }];
        return;
    }
    MCOIMAPSession *imap = [MCOIMAPSession new];
    imap.hostname = host; imap.port = port; imap.username = username; imap.password = password;
    imap.connectionType = security; imap.checkCertificateEnabled = YES; imap.timeout = 30;
    imap.maximumConnections = 1;
    SMResult done = ^(NSDictionary *result, NSInteger error) {
        (void)imap;
        finish(result, error);
    };
    if ([action isEqual:@"folders"]) {
        [[imap fetchAllFoldersOperation] start:^(NSError *e, NSArray<MCOIMAPFolder *> *folders) {
            if (e) { done(nil, failure(e)); return; }
            NSMutableArray *list = [NSMutableArray array];
            for (MCOIMAPFolder *f in folders) {
                if ((f.flags & MCOIMAPFolderFlagNoSelect) || !f.path.length) continue;
                [list addObject:@{@"id":f.path,@"role":folderRole(f)}];
            }
            done(@{@"folders":list}, 0);
        }];
        return;
    }
    NSString *folder = args[@"folder"];
    if ([action isEqual:@"append"]) {
        [[imap appendMessageOperationWithFolder:folder messageData:args[@"data"] flags:MCOMessageFlagSeen]
         start:^(NSError *e, uint32_t newUID) { done(e ? nil : @{}, e ? failure(e) : 0); }];
        return;
    }
    [[imap folderInfoOperation:folder] start:^(NSError *e, MCOIMAPFolderInfo *info) {
        if (e || !info) { done(nil, failure(e)); return; }
        if ([action isEqual:@"page"]) {
            NSUInteger count = MAX(0, info.messageCount);
            if (count <= offset) { done(@{@"rows":@[],@"more":@NO},0); return; }
            NSUInteger last = count-offset;
            NSUInteger page = MIN(last,limit);
            // MCORange's second argument is the inclusive difference.
            MCOIndexSet *numbers = [MCOIndexSet indexSetWithRange:MCORangeMake(last-page+1, page-1)];
            MCOIMAPMessagesRequestKind fields = MCOIMAPMessagesRequestKindHeaders | MCOIMAPMessagesRequestKindFlags |
                MCOIMAPMessagesRequestKindInternalDate | MCOIMAPMessagesRequestKindSize | MCOIMAPMessagesRequestKindStructure;
            [[imap fetchMessagesByNumberOperationWithFolder:folder requestKind:fields numbers:numbers]
                start:^(NSError *error, NSArray<MCOIMAPMessage *> *messages, MCOIndexSet *vanished) {
                if (error) { done(nil, failure(error)); return; }
                NSMutableArray *rows = [NSMutableArray array];
                for (MCOIMAPMessage *m in messages) {
                    if (!m.uid || (m.flags & MCOMessageFlagDeleted)) continue;
                    NSMutableDictionary *item = [envelope(m.header) mutableCopy];
                    [item addEntriesFromDictionary:@{@"id":@(m.uid).stringValue,@"epoch":@(info.uidValidity),
                        @"size":@(m.size),@"seen":@((m.flags & MCOMessageFlagSeen)!=0),
                        @"starred":@((m.flags & MCOMessageFlagFlagged)!=0),@"attached":@(m.attachments.count>0)}];
                    [rows addObject:item];
                }
                done(@{@"rows":rows,@"more":@(last>page)},0);
            }];
            return;
        }
        uint32_t uid = (uint32_t)target.longLongValue;
        if (uid == 0 || !info.uidValidity || info.uidValidity != [args[@"epoch"] unsignedIntValue]) {
            done(nil, 4);
            return;
        }
        MCOIndexSet *uids = [MCOIndexSet indexSetWithIndex:uid];
        if ([action isEqual:@"read"]) {
            [[imap fetchMessageOperationWithFolder:folder uid:uid] start:^(NSError *error, NSData *data) {
                done(data && !error ? @{@"data":data} : nil, error ? failure(error) : 0);
            }];
        } else if ([action isEqual:@"move"]) {
            [[imap moveMessagesOperationWithFolder:folder uids:uids destFolder:args[@"destination"]]
             start:^(NSError *error, NSDictionary *map) { done(error ? nil : @{}, error ? failure(error) : 0); }];
        } else {
            MCOMessageFlag flag = [action isEqual:@"seen"] ? MCOMessageFlagSeen : MCOMessageFlagFlagged;
            MCOIMAPStoreFlagsRequestKind op = [args[@"value"] boolValue] ? MCOIMAPStoreFlagsRequestKindAdd : MCOIMAPStoreFlagsRequestKindRemove;
            [[imap storeFlagsOperationWithFolder:folder uids:uids kind:op flags:flag]
             start:^(NSError *error) { done(error ? nil : @{}, error ? failure(error) : 0); }];
        }
    }];
}
@end
