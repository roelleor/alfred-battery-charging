#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <unistd.h>

// PowerUI is the macOS service behind Battery settings and Charge to Full Now.
@protocol BatteryChargeClient <NSObject>
- (instancetype)initWithClientName:(NSString *)name;
- (BOOL)isMCLSupported;
- (NSUInteger)isMCLCurrentlyEnabled:(NSError **)error;
- (unsigned char)getMCLLimitWithError:(NSError **)error;
- (NSArray<NSNumber *> *)availableChargeLimitsWithError:(NSError **)error;
- (BOOL)temporarilyDisableMCL:(NSError **)error;
- (BOOL)temporarilyEnableCharging:(NSError **)error;
- (BOOL)enableMCL:(NSError **)error;
- (BOOL)disableMCL:(NSError **)error;
- (BOOL)setMCLLimit:(unsigned char)limit error:(NSError **)error;
- (BOOL)smartChargingUIState:(NSUInteger *)state
                 chargeLimit:(NSUInteger *)limit
     chargingOverrideAllowed:(BOOL *)allowed
                   withError:(NSError **)error;
@end

typedef NS_ENUM(NSUInteger, ChargeLimitMode) {
    ChargeLimitOff = 0,
    ChargeLimitTemporarilyOverridden = 3
};

static int report(NSString *message, int result) {
    fprintf(result == 0 ? stdout : stderr, "%s\n", message.UTF8String);
    return result;
}

static int failure(NSString *message, NSError *error) {
    if (error != nil) {
        message = [NSString stringWithFormat:@"%@ %@", message, error.localizedDescription];
    }
    return report(message, 1);
}

static id<BatteryChargeClient> makeClient(void) {
    if (!dlopen("/System/Library/PrivateFrameworks/PowerUI.framework/PowerUI", RTLD_NOW | RTLD_LOCAL)) {
        return nil;
    }
    Class type = NSClassFromString(@"PowerUISmartChargeClient");
    if (![type instancesRespondToSelector:@selector(initWithClientName:)]) {
        return nil;
    }
    id<BatteryChargeClient> client = [(id<BatteryChargeClient>)[type alloc]
        initWithClientName:@"Alfred Battery Charging"];
    if (![client respondsToSelector:@selector(isMCLSupported)] || ![client isMCLSupported]) {
        return nil;
    }
    return client;
}

static int topUp(id<BatteryChargeClient> client, NSUInteger mode, BOOL timed) {
    if (mode == ChargeLimitTemporarilyOverridden) {
        return timed ? 0 : report(@"Charge to Full Now is already active.", 0);
    }

    NSError *error = nil;
    BOOL accepted;
    if (mode != ChargeLimitOff) {
        accepted = [client temporarilyDisableMCL:&error];
    } else {
        // Only a charge-limit override can be reversed by stopTopUp.
        if (timed) {
            return failure(@"Set a charge limit below 100% first.", nil);
        }
        NSUInteger state = 0, limit = 0;
        BOOL allowed = NO;
        if (![client smartChargingUIState:&state chargeLimit:&limit
                   chargingOverrideAllowed:&allowed withError:&error] || error != nil) {
            return failure(@"Could not read the macOS charging state.", error);
        }
        if (!allowed) {
            return report(@"macOS has no charge limit or charging hold to override.", 0);
        }
        accepted = [client temporarilyEnableCharging:&error];
    }
    if (!accepted || error != nil) {
        return failure(@"macOS did not accept Charge to Full Now.", error);
    }
    return timed ? 0 : report(@"Requested Charge to Full Now from macOS.", 0);
}

// Cancel a charge-limit override and let macOS restore the saved limit.
static int stopTopUp(id<BatteryChargeClient> client, NSUInteger mode) {
    if (mode != ChargeLimitTemporarilyOverridden) {
        return report(@"No temporary charge limit override is active.", 0);
    }

    NSError *error = nil;
    if (![client enableMCL:&error] || error != nil) {
        return failure(@"macOS could not restore its charge limit.", error);
    }

    for (int attempt = 0; attempt < 10; attempt++) {
        NSUInteger restoredMode = [client isMCLCurrentlyEnabled:&error];
        if (error == nil && restoredMode != ChargeLimitOff && restoredMode != ChargeLimitTemporarilyOverridden) {
            unsigned char limit = [client getMCLLimitWithError:&error];
            if (error == nil) {
                return report([NSString stringWithFormat:@"Top up disabled. Charge limit restored to %u%%.", limit], 0);
            }
        }
        usleep(100000);
        error = nil;
    }
    return failure(@"macOS did not confirm that the charge limit was restored.", nil);
}

static int setLimit(id<BatteryChargeClient> client, unsigned char target, NSUInteger mode) {
    NSError *error = nil;
    NSArray<NSNumber *> *limits = [client availableChargeLimitsWithError:&error];
    if (limits.count == 0 || error != nil) {
        return failure(@"Could not read the supported macOS charge limits.", error);
    }
    if (![limits containsObject:@(target)]) {
        return failure(@"Choose 80%, 85%, 90%, 95%, or 100%.", nil);
    }

    // End an active override before writing the target. Enabling the limit
    // afterward could restore the old target and overwrite the new one.
    if (mode == ChargeLimitTemporarilyOverridden || (mode == ChargeLimitOff && target < 100)) {
        if (![client enableMCL:&error] || error != nil) {
            return failure(@"macOS could not re-enable its charge limit.", error);
        }
    }

    BOOL accepted;
    if (target == 100) {
        accepted = mode == ChargeLimitOff || [client disableMCL:&error];
    } else {
        accepted = [client setMCLLimit:target error:&error];
    }
    if (!accepted || error != nil) {
        return failure(@"macOS did not accept the requested charge limit.", error);
    }

    for (int attempt = 0; attempt < 10; attempt++) {
        NSUInteger actualMode = [client isMCLCurrentlyEnabled:&error];
        if (error == nil) {
            if (target == 100 && actualMode == ChargeLimitOff) {
                return report(@"Charge limit set to 100%.", 0);
            }
            if (target < 100 && actualMode != ChargeLimitOff && actualMode != ChargeLimitTemporarilyOverridden) {
                unsigned char actual = [client getMCLLimitWithError:&error];
                if (error == nil && actual == target) {
                    return report([NSString stringWithFormat:@"Charge limit set to %u%%.", target], 0);
                }
            }
        }
        usleep(100000);
        error = nil;
    }
    return failure(@"macOS did not confirm the requested charge limit.", nil);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 2) {
            return failure(@"Use top up enable, top up disable, or charge limit in Alfred.", nil);
        }

        NSString *command = [NSString stringWithUTF8String:argv[1]];
        BOOL settingLimit = [command isEqualToString:@"limit"];
        BOOL readingStatus = [command isEqualToString:@"status"];
        BOOL timed = [command isEqualToString:@"timed-full"];
        BOOL requestingFull = timed || [command isEqualToString:@"full"];
        BOOL stoppingTopUp = [command isEqualToString:@"disable-top-up"];
        unsigned char target = 80;
        if (settingLimit && argc > 2) {
            NSString *value = [[NSString stringWithUTF8String:argv[2]]
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (value.length > 0) {
                if ([value hasSuffix:@"%"]) {
                    value = [value substringToIndex:value.length - 1];
                }
                if (![@[@"80", @"85", @"90", @"95", @"100"] containsObject:value]) {
                    return failure(@"Choose 80%, 85%, 90%, 95%, or 100%.", nil);
                }
                target = (unsigned char)value.intValue;
            }
        }
        if (!settingLimit && !readingStatus && !requestingFull && !stoppingTopUp) {
            return failure(@"Use top up enable, top up disable, or charge limit in Alfred.", nil);
        }

        @try {
            id<BatteryChargeClient> client = makeClient();
            if (!client) {
                return failure(@"Native charge limits require a compatible Apple silicon Mac.", nil);
            }

            NSError *error = nil;
            NSUInteger mode = [client isMCLCurrentlyEnabled:&error];
            if (error != nil) {
                return failure(@"Could not read the macOS charge limit.", error);
            }
            if (readingStatus) {
                unsigned char limit = [client getMCLLimitWithError:&error];
                NSArray *available = [client availableChargeLimitsWithError:&error];
                if (error != nil) {
                    return failure(@"Could not read the macOS charging status.", error);
                }
                return report([NSString stringWithFormat:@"Mode: %lu, limit: %u, available: %@",
                               (unsigned long)mode, limit, [available componentsJoinedByString:@", "]], 0);
            }
            if (stoppingTopUp) {
                return stopTopUp(client, mode);
            }
            return settingLimit ? setLimit(client, target, mode) : topUp(client, mode, timed);
        } @catch (NSException *exception) {
            return failure(@"macOS charging controls are unavailable on this version.", nil);
        }
    }
}
