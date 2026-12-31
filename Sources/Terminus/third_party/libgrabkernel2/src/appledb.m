//
//  appledb.m
//  libgrabkernel2
//
//  Created by Dhinak G on 3/4/24.
//

#import <Foundation/Foundation.h>
#import <sys/utsname.h>
#if !TARGET_OS_OSX
#import <UIKit/UIKit.h>
#endif
#import <sys/sysctl.h>
#import "utils.h"

#define BASE_URL @"https://api.appledb.dev/ios/"
#define ALL_VERSIONS BASE_URL @"main.json.xz"

NSArray *hostsNeedingAuth = @[@"adcdownload.apple.com", @"download.developer.apple.com", @"developer.apple.com"];

static inline NSString *apiURLForBuild(NSString *osStr, NSString *build) {
    return [NSString stringWithFormat:@"https://api.appledb.dev/ios/%@;%@.json", osStr, build];
}

static NSData *makeSynchronousRequest(NSString *url, NSError **error) {
    dispatch_semaphore_t semaphore = dispatch_semaphore_create(0);
    __block NSData *data = nil;
    __block NSError *taskError = nil;
    NSURLSessionConfiguration *configuration =
        NSURLSessionConfiguration.ephemeralSessionConfiguration;
    configuration.timeoutIntervalForRequest = 30;
    configuration.timeoutIntervalForResource = 90;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:configuration];

    NSURLSessionDataTask *task = [session dataTaskWithURL:[NSURL URLWithString:url]
                                        completionHandler:^(NSData *taskData, NSURLResponse *response, NSError *error) {
                                            NSHTTPURLResponse *http =
                                                [response isKindOfClass:NSHTTPURLResponse.class] ?
                                                    (NSHTTPURLResponse *)response : nil;
                                            data = taskData;
                                            taskError = error;
                                            if (!taskError && (!http || http.statusCode < 200 || http.statusCode >= 300)) {
                                                taskError = [NSError errorWithDomain:NSURLErrorDomain
                                                    code:NSURLErrorBadServerResponse userInfo:nil];
                                                data = nil;
                                            }
                                            dispatch_semaphore_signal(semaphore);
                                        }];
    [task resume];

    if (dispatch_semaphore_wait(semaphore,
            dispatch_time(DISPATCH_TIME_NOW, 95 * NSEC_PER_SEC)) != 0) {
        [task cancel];
        taskError = [NSError errorWithDomain:NSURLErrorDomain
            code:NSURLErrorTimedOut userInfo:nil];
        data = nil;
    }
    [session finishTasksAndInvalidate];

    if (error) {
        *error = taskError;
    }

    return data;
}

static NSString *bestLinkFromSources(NSArray<NSDictionary<NSString *, id> *> *sources, NSString *modelIdentifier, bool *isOTA) {
    if (![sources isKindOfClass:NSArray.class]) return nil;
    for (id sourceObj in sources) {
        if (![sourceObj isKindOfClass:NSDictionary.class]) continue;
        NSDictionary<NSString *, id> *source = sourceObj;
        NSArray *deviceMap = [source[@"deviceMap"] isKindOfClass:NSArray.class] ? source[@"deviceMap"] : nil;
        if (![deviceMap containsObject:modelIdentifier]) {
            DBGLOG("Skipping source that does not include device: %s\n", [deviceMap componentsJoinedByString:@", "].UTF8String);
            continue;
        }

        NSString *type = [source[@"type"] isKindOfClass:NSString.class] ? source[@"type"] : nil;
        if (!type || ![@[@"ota", @"ipsw"] containsObject:type]) {
            DBGLOG("Skipping source type: %s\n", type.UTF8String ?: "(invalid)");
            continue;
        }

        if ([type isEqualToString:@"ota"] && source[@"prerequisiteBuild"]) {
            // ignore deltas
            DBGLOG("Skipping OTA source with prerequisite build: %s\n", [source[@"prerequisiteBuild"] description].UTF8String);
            continue;
        }

        NSArray *links = [source[@"links"] isKindOfClass:NSArray.class] ? source[@"links"] : nil;
        for (id linkObj in links) {
            if (![linkObj isKindOfClass:NSDictionary.class]) continue;
            NSDictionary<NSString *, id> *link = linkObj;
            NSString *urlString = [link[@"url"] isKindOfClass:NSString.class] ? link[@"url"] : nil;
            if (!urlString.length) continue;
            NSURL *url = [NSURL URLWithString:urlString];
            if (!url || ![url.scheme.lowercaseString isEqualToString:@"https"] || url.host.length == 0) {
                DBGLOG("Skipping non-HTTPS link: %s\n", urlString.UTF8String);
                continue;
            }
            if ([hostsNeedingAuth containsObject:url.host]) {
                DBGLOG("Skipping link that needs authentication: %s\n", url.absoluteString.UTF8String);
                continue;
            }

            if (![link[@"active"] boolValue]) {
                DBGLOG("Skipping inactive link: %s\n", url.absoluteString.UTF8String);
                continue;
            }

            if (isOTA) {
                *isOTA = [type isEqualToString:@"ota"];
            }
            LOG("Found firmware URL: %s (OTA: %s)\n", url.absoluteString.UTF8String, *isOTA ? "yes" : "no");
            return urlString;
        }
    }

    return nil;
}

static NSString *getFirmwareURLFromAll(NSString *osStr, NSString *build, NSString *modelIdentifier, bool *isOTA) {
    NSError *error = nil;
    NSData *compressed = makeSynchronousRequest(ALL_VERSIONS, &error);
    if (error) {
        ERRLOG("Failed to fetch API data: %s\n", error.localizedDescription.UTF8String);
        return nil;
    }

    NSData *decompressed = [compressed decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZMA error:&error];
    if (error) {
        ERRLOG("Failed to decompress API data: %s\n", error.localizedDescription.UTF8String);
        return nil;
    }

    NSArray *json = [NSJSONSerialization JSONObjectWithData:decompressed options:0 error:&error];
    if (error) {
        ERRLOG("Failed to parse API data: %s\n", error.localizedDescription.UTF8String);
        return nil;
    }

    if (![json isKindOfClass:NSArray.class]) return nil;
    for (id firmwareObj in json) {
        if (![firmwareObj isKindOfClass:NSDictionary.class]) continue;
        NSDictionary<NSString *, id> *firmware = firmwareObj;
        if ([firmware[@"osStr"] isEqual:osStr] && [firmware[@"build"] isEqual:build]) {
            NSString *firmwareURL = bestLinkFromSources(firmware[@"sources"], modelIdentifier, isOTA);
            if (!firmwareURL) {
                DBGLOG("No suitable links found for firmware: %s\n", [firmware[@"key"] UTF8String]);
            } else {
                return firmwareURL;
            }
        }
    }

    return nil;
}

static NSString *getFirmwareURLFromDirect(NSString *osStr, NSString *build, NSString *modelIdentifier, bool *isOTA) {
    NSString *apiURL = apiURLForBuild(osStr, build);
    if (!apiURL) {
        ERRLOG("Failed to get API URL!\n");
        return nil;
    }

    NSError *error = nil;
    NSData *data = makeSynchronousRequest(apiURL, &error);
    if (error) {
        ERRLOG("Failed to fetch API data: %s\n", error.localizedDescription.UTF8String);
        return nil;
    }

    id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
    if (error) {
        ERRLOG("Failed to parse API data: %s\n", error.localizedDescription.UTF8String);
        return nil;
    }
    if (![json isKindOfClass:NSDictionary.class]) return nil;

    NSString *firmwareURL = bestLinkFromSources(((NSDictionary *)json)[@"sources"], modelIdentifier, isOTA);
    if (!firmwareURL) {
        return nil;
    }

    return firmwareURL;
}

NSString *getFirmwareURLFor(NSString *osStr, NSString *build, NSString *modelIdentifier, bool *isOTA) {
    NSString *firmwareURL = getFirmwareURLFromDirect(osStr, build, modelIdentifier, isOTA);
    if (!firmwareURL) {
        DBGLOG("Failed to get firmware URL from direct API, checking all versions...\n");
        firmwareURL = getFirmwareURLFromAll(osStr, build, modelIdentifier, isOTA);
    }

    if (!firmwareURL) {
        ERRLOG("Failed to find a firmware URL!\n");
        return nil;
    }

    return firmwareURL;
}

NSString *getFirmwareURL(bool *isOTA) {
    NSString *osStr = getOsStr();
    NSString *build = getBuild();
    NSString *modelIdentifier = getModelIdentifier();

    if (!osStr || !build || !modelIdentifier) {
        return nil;
    }

    return getFirmwareURLFor(osStr, build, modelIdentifier, isOTA);
}
