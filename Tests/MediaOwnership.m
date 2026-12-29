// Exercise the same ARC boundary as the stream without contacting a player.
#import <Foundation/Foundation.h>
#import "adapter/commands.h"
#import "adapter/globals.h"
#include <assert.h>
#include <stdio.h>

MediaRemote *g_mediaRemote;
dispatch_queue_t g_serialdispatchQueue;

@interface TestCommand : NSObject
@property(nonatomic) NSInteger command;
@property(nonatomic) BOOL enabled;
@end
@implementation TestCommand
@end

static NSArray *cached;

static void deliver(dispatch_queue_t queue, MRMediaRemoteCopiedCommandsHandler handler) {
    // The ns_consumed handler takes one reference per callback, even if
    // the provider reuses an array. The cache owns its own reference.
    assert(queue == g_serialdispatchQueue);
    handler(cached);
}

@interface TestRemote : NSObject
@end
@implementation TestRemote
- (MRMediaRemoteCopySupportedCommands_t)copySupportedCommands { return deliver; }
@end

int main(void) {
    @autoreleasepool {
        g_mediaRemote = (MediaRemote *)[TestRemote new];
        g_serialdispatchQueue = dispatch_get_main_queue();
        __block NSArray *out;
        for (int i = 0; i < 500; ++i) {
            __weak NSArray *weakList;
            __weak TestCommand *weakCommand;
            @autoreleasepool {
                TestCommand *seek = [TestCommand new];
                seek.command = 24;
                seek.enabled = i % 2;
                TestCommand *pause = [TestCommand new];
                pause.command = 2;
                pause.enabled = YES;
                cached = @[seek, pause];
                weakList = cached;
                weakCommand = seek;
                for (int j = 0; j < 20; ++j) {
                    fetchSupportedCommands(^(NSArray *list) { out = list; });
                    assert(weakList && out.count == 2);
                    assert([out[0][@"id"] integerValue] == 2);
                    assert([out[1][@"id"] integerValue] == 24);
                    assert([out[1][@"enabled"] boolValue] == (i % 2));
                }
                // Converting per-player borrowed data must leave the cache live.
                assert([convertSupportedCommandsList(cached) isEqual:out]);
                assert(cached.count == 2);
                cached = nil;
            }
            assert(weakList == nil && weakCommand == nil);
            assert(out.count == 2);
        }
        fetchSupportedCommands(^(NSArray *list) { out = list; });
        assert(out.count == 0);
        puts("PASS — 10,000 owned command callbacks, 500 cache replacements, borrowed lists and seek capability");
    }
}
