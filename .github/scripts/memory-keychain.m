// A keychain in memory for the unit tests on the Mac. macOS opens the data protection keychain only to an app
// with a provisioning profile, which a build machine does not have. Loaded into the test app, this takes the
// place of the system's four calls, so the tests also never reach the keychain of the person who runs them.
// The tests on the simulator use the system's keychain.
#import <Foundation/Foundation.h>
#import <Security/Security.h>

static NSMutableArray<NSMutableDictionary *> *items;

__attribute__((constructor)) static void prepare(void) {
    items = [NSMutableArray new];
}

#define KEY(name) ((__bridge NSString *)name)

static NSArray<NSString *> *identity(void) {
    return @[KEY(kSecClass), KEY(kSecAttrService), KEY(kSecAttrAccount)];
}

static BOOL isSynchronized(NSDictionary *item) {
    return [item[KEY(kSecAttrSynchronizable)] isEqual:@YES];
}

/// As in the system's keychain, a query that does not mention iCloud finds only the items that are not in it.
static BOOL matches(NSDictionary *item, NSDictionary *query) {
    for (NSString *key in [identity() arrayByAddingObjectsFromArray:@[KEY(kSecAttrAccessible), KEY(kSecAttrAccessGroup)]]) {
        if (query[key] && ![query[key] isEqual:item[key]]) return NO;
    }
    if ([query[KEY(kSecAttrSynchronizable)] isEqual:KEY(kSecAttrSynchronizableAny)]) return YES;
    return isSynchronized(item) == isSynchronized(query);
}

static NSArray<NSMutableDictionary *> *found(NSDictionary *query) {
    return [items filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *item, NSDictionary *_) {
        return matches(item, query);
    }]];
}

static NSDictionary *stored(NSDictionary *query) {
    NSMutableDictionary *item = [query mutableCopy];
    [item removeObjectsForKeys:@[KEY(kSecUseDataProtectionKeychain), KEY(kSecReturnData), KEY(kSecReturnAttributes),
                                 KEY(kSecMatchLimit), KEY(kSecUseAuthenticationContext)]];
    return item;
}

static BOOL isTaken(NSDictionary *item, NSDictionary *except) {
    for (NSDictionary *other in items) {
        if (other == except || isSynchronized(other) != isSynchronized(item)) continue;
        BOOL same = YES;
        for (NSString *key in identity()) same = same && (other[key] == item[key] || [other[key] isEqual:item[key]]);
        if (same) return YES;
    }
    return NO;
}

static id answer(NSDictionary *item, NSDictionary *query) {
    BOOL wantsData = [query[KEY(kSecReturnData)] boolValue];
    if (![query[KEY(kSecReturnAttributes)] boolValue]) return wantsData ? item[KEY(kSecValueData)] : nil;
    NSMutableDictionary *attributes = [item mutableCopy];
    if (!wantsData) [attributes removeObjectForKey:KEY(kSecValueData)];
    return attributes;
}

static OSStatus memoryAdd(CFDictionaryRef attributes, CFTypeRef *result) {
    @synchronized (items) {
        NSMutableDictionary *item = [stored((__bridge NSDictionary *)attributes) mutableCopy];
        if (isTaken(item, nil)) return errSecDuplicateItem;
        if (!item[KEY(kSecAttrAccessible)] && !item[KEY(kSecAttrAccessControl)]) {
            item[KEY(kSecAttrAccessible)] = KEY(kSecAttrAccessibleWhenUnlocked);
        }
        [items addObject:item];
        return errSecSuccess;
    }
}

static OSStatus memoryCopy(CFDictionaryRef dictionary, CFTypeRef *result) {
    @synchronized (items) {
        NSDictionary *query = (__bridge NSDictionary *)dictionary;
        NSArray *matching = found(query);
        if (matching.count == 0) return errSecItemNotFound;
        if (!result) return errSecSuccess;
        if ([query[KEY(kSecMatchLimit)] isEqual:KEY(kSecMatchLimitAll)]) {
            NSMutableArray *answers = [NSMutableArray new];
            for (NSDictionary *item in matching) {
                id one = answer(item, query);
                if (one) [answers addObject:one];
            }
            *result = CFBridgingRetain(answers);
        } else {
            *result = CFBridgingRetain(answer(matching.firstObject, query));
        }
        return errSecSuccess;
    }
}

static OSStatus memoryUpdate(CFDictionaryRef dictionary, CFDictionaryRef changes) {
    @synchronized (items) {
        NSArray<NSMutableDictionary *> *matching = found((__bridge NSDictionary *)dictionary);
        if (matching.count == 0) return errSecItemNotFound;
        for (NSMutableDictionary *item in matching) {
            NSMutableDictionary *changed = [item mutableCopy];
            [changed addEntriesFromDictionary:stored((__bridge NSDictionary *)changes)];
            if (isTaken(changed, item)) return errSecDuplicateItem;
            [item setDictionary:changed];
        }
        return errSecSuccess;
    }
}

static OSStatus memoryDelete(CFDictionaryRef dictionary) {
    @synchronized (items) {
        NSArray *matching = found((__bridge NSDictionary *)dictionary);
        if (matching.count == 0) return errSecItemNotFound;
        for (id item in matching) [items removeObjectIdenticalTo:item];
        return errSecSuccess;
    }
}

__attribute__((used, section("__DATA,__interpose"))) static const struct { const void *replacement, *original; } replaced[] = {
    { (const void *)memoryAdd, (const void *)SecItemAdd },
    { (const void *)memoryCopy, (const void *)SecItemCopyMatching },
    { (const void *)memoryUpdate, (const void *)SecItemUpdate },
    { (const void *)memoryDelete, (const void *)SecItemDelete },
};
