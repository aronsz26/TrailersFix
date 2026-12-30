// TrailersFix - brings Apple's iTunes Movie Trailers app back to life: 1.2.3 (iOS 4.3) and 1.3 (iOS 7).
//
// trailers.apple.com no longer has any data. Every list and movie page in the app goes through
// -[WebServicesAdaptor returnStringFromURL:errorMessage:error:], so that one method now answers
// with the app's old JSON format, made from Apple's public iTunes movie feeds.
// There is no source for theaters and showtimes, so that tab only says why it is empty.
//
// NSURL and friends only via objc_getClass: the 9.3 SDK has them in other frameworks than iOS 5 and 6.

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <pthread.h>
#import <dlfcn.h>
#import <Security/Security.h>
#import "root.h"
#ifndef TF_TEST
#import <UIKit/UIKit.h>
#endif

#define K(name) ((id)objc_getClass(name))
#define FEED @"https://itunes.apple.com/us/rss/topmovies/limit=100/"
#define MAX_AGE (6 * 3600)
// iTunes ids of big new movies that are in no chart, {"ids": ["123", ...]}. Works without it, too.
#ifndef NEW_MOVIES
#define NEW_MOVIES @"http://classicproject.app/trailersfix/movies.json"
#endif

#ifdef DEBUG
static void TFLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[[NSString alloc] initWithFormat:format arguments:args] autorelease];
    va_end(args);
    FILE *f = fopen([[NSTemporaryDirectory() stringByAppendingPathComponent:@"TrailersFix.log"] fileSystemRepresentation], "a");
    if (!f) return;
    fprintf(f, "%.1f %s\n", CFAbsoluteTimeGetCurrent(), [line UTF8String]);
    fclose(f);
}
#else
#define TFLog(...) do {} while (0)
#endif

// iTunes genre id -> genre name the app filters by
static NSDictionary *TFGenres(void) {
    return [NSDictionary dictionaryWithObjectsAndKeys:
        @"Action and Adventure", @"4401", @"Comedy", @"4404", @"Documentary", @"4405", @"Drama", @"4406",
        @"Horror", @"4408", @"Family", @"4410", @"Musical", @"4411", @"Romance", @"4412",
        @"Science Fiction", @"4413", @"Thriller", @"4416", nil];
}

// The other iTunes genres. The app has no filter for them, their movies are in the lists without one.
static NSArray *TFMoreGenres(void) {
    return [@"4402 4403 4407 4409 4414 4415 4417 4418 4419 4420 4421 4422 4423 4424 4425 4429 4431 4432 4433 4434"
        componentsSeparatedByString:@" "];
}

static NSString *TFString(id value) {
    if ([value isKindOfClass:[NSString class]]) return value;
    return [value isKindOfClass:[NSNumber class]] ? [value stringValue] : nil;
}

static NSDictionary *TFDict(id value) {
    return [value isKindOfClass:[NSDictionary class]] ? value : nil;
}

static NSArray *TFArray(id value) {
    if ([value isKindOfClass:[NSArray class]]) return value;
    return value && ![value isKindOfClass:[NSNull class]] ? [NSArray arrayWithObject:value] : [NSArray array];
}

// iTunes certificates end at DigiCert Global Root G2. That root is from August 2013, so iOS 5 and 6
// do not know it. The tweak brings it along and uses it for its own requests only.
@interface TFRequest : NSObject {
@public
    NSMutableData *data;
    long status, error;
    BOOL done;
}
@end

@implementation TFRequest
- (void)dealloc { [data release]; [super dealloc]; }

- (void)connection:(NSURLConnection *)connection willSendRequestForAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge {
    id sender = [challenge sender];
    if (![[[challenge protectionSpace] authenticationMethod] isEqualToString:@"NSURLAuthenticationMethodServerTrust"]) {
        [sender performDefaultHandlingForAuthenticationChallenge:challenge];
        return;
    }
    SecTrustRef trust = [[challenge protectionSpace] serverTrust];
    SecTrustResultType result = kSecTrustResultInvalid;
    CFDataRef der = CFDataCreate(NULL, TFRoot, sizeof(TFRoot));
    SecCertificateRef root = SecCertificateCreateWithData(NULL, der);
    if (root) {
        CFArrayRef roots = CFArrayCreate(NULL, (const void **)&root, 1, &kCFTypeArrayCallBacks);
        SecTrustSetAnchorCertificates(trust, roots);
#ifndef TF_ONLY_OWN_ROOT
        SecTrustSetAnchorCertificatesOnly(trust, false); // the roots of the device stay valid
#endif
        CFRelease(roots);
        CFRelease(root);
    }
    CFRelease(der);
    if (SecTrustEvaluate(trust, &result) == errSecSuccess && (result == kSecTrustResultUnspecified || result == kSecTrustResultProceed))
        [sender useCredential:[K("NSURLCredential") credentialForTrust:trust] forAuthenticationChallenge:challenge];
    else {
        TFLog(@"certificate refused: %u", (unsigned)result);
        [sender cancelAuthenticationChallenge:challenge];
    }
}

- (void)connection:(NSURLConnection *)connection didReceiveResponse:(NSURLResponse *)response {
    status = [(id)response statusCode];
    [data setLength:0];
}
- (void)connection:(NSURLConnection *)connection didReceiveData:(NSData *)part { [data appendData:part]; }
- (void)connectionDidFinishLoading:(NSURLConnection *)connection { done = YES; }
- (void)connection:(NSURLConnection *)connection didFailWithError:(NSError *)problem {
    error = [problem code];
    [data setLength:0];
    done = YES;
}
@end

// Waits for the answer, like the app's own method did
static id TFLoad(NSString *address) {
    id url = [K("NSURL") URLWithString:address];
    if (!url) return nil;
    id request = [K("NSURLRequest") requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20];
    TFRequest *answer = [[TFRequest new] autorelease];
    answer->data = [K("NSMutableData") new];
    NSURLConnection *connection = [[K("NSURLConnection") alloc] initWithRequest:request delegate:answer startImmediately:NO];
    id loop = [K("NSRunLoop") currentRunLoop];
    [connection scheduleInRunLoop:loop forMode:@"TrailersFix"];
    [connection start];
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:25];
    while (!answer->done && [end timeIntervalSinceNow] > 0)
        [loop runMode:@"TrailersFix" beforeDate:end];
    [connection cancel];
    [connection release];
    id json = answer->done && answer->data.length ? [NSJSONSerialization JSONObjectWithData:answer->data options:0 error:NULL] : nil;
    TFLog(@"load %@ -> %ld, %lu bytes, json %d, error %ld", address, answer->status,
        (unsigned long)answer->data.length, json != nil, answer->error);
    return json;
}

static NSString *TFJSON(id object) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:object options:0 error:NULL];
    return data ? [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease] : nil;
}

// Pictures and trailers are loaded by the app itself. Apple still serves them without TLS.
static NSString *TFPlain(NSString *address) {
    return [address hasPrefix:@"https://"] ? [@"http://" stringByAppendingString:[address substringFromIndex:8]] : address;
}

// mzstatic makes any size: last path component = <width>x<height><crop>.jpg ("bb" fits, "fa" fills)
static NSString *TFArtwork(NSString *art, NSString *size) {
    NSRange slash = [art rangeOfString:@"/" options:NSBackwardsSearch];
    if (slash.location == NSNotFound) return nil;
    return TFPlain([[art substringToIndex:slash.location + 1] stringByAppendingFormat:@"%@.jpg", size]);
}

// "(c) 2026 Lions Gate Entertainment Inc. All Rights Reserved." -> "Lions Gate Entertainment Inc."
static NSString *TFStudio(NSString *rights) {
    NSRange end = [rights rangeOfString:@"All Rights Reserved" options:NSCaseInsensitiveSearch];
    if (end.location != NSNotFound) rights = [rights substringToIndex:end.location];
    NSMutableCharacterSet *skip = [NSMutableCharacterSet characterSetWithCharactersInString:@"\u00a9(cC),;-\u2013 "];
    [skip formUnionWithCharacterSet:[NSCharacterSet decimalDigitCharacterSet]];
    NSUInteger i = 0;
    while (i < rights.length && [skip characterIsMember:[rights characterAtIndex:i]]) i++;
    // the skip set eats a leading capital C of a name ("Columbia"), so step back over letters
    while (i > 0 && [[NSCharacterSet letterCharacterSet] characterIsMember:[rights characterAtIndex:i - 1]]) i--;
    if ([[rights substringFromIndex:i] hasPrefix:@"c) "]) i += 3;
    NSString *studio = [[rights substringFromIndex:i] stringByTrimmingCharactersInSet:
        [NSCharacterSet characterSetWithCharactersInString:@" ,;0123456789"]];
    return studio.length > 60 ? @"" : studio;
}

// MARK: - Catalog

// One movie of the RSS feed, only what the app needs
static NSDictionary *TFMovieFromFeed(NSDictionary *entry, NSString *genre) {
    NSString *uid = TFString([[[entry objectForKey:@"id"] objectForKey:@"attributes"] objectForKey:@"im:id"]);
    NSString *title = TFString([[entry objectForKey:@"im:name"] objectForKey:@"label"]);
    NSString *art = TFString([[TFArray([entry objectForKey:@"im:image"]) lastObject] objectForKey:@"label"]);
    NSString *date = TFString([[entry objectForKey:@"im:releaseDate"] objectForKey:@"label"]);
    NSString *video = nil, *length = nil, *page = nil;
    for (NSDictionary *link in TFArray([entry objectForKey:@"link"])) {
        NSDictionary *a = [link objectForKey:@"attributes"];
        if ([TFString([a objectForKey:@"im:assetType"]) isEqualToString:@"preview"]) {
            video = TFString([a objectForKey:@"href"]);
            length = TFString([[link objectForKey:@"im:duration"] objectForKey:@"label"]);
        } else if (!page) page = TFString([a objectForKey:@"href"]);
    }
    if (!uid || !title || !art || !video) return nil;
    if (!genre) {
        genre = [TFGenres() objectForKey:TFString([[[entry objectForKey:@"category"] objectForKey:@"attributes"] objectForKey:@"im:id"])];
    }
    NSMutableDictionary *movie = [NSMutableDictionary dictionaryWithObjectsAndKeys:
        uid, @"id", title, @"title", art, @"art", video, @"video", nil];
    [movie setObject:date.length >= 10 ? [date substringToIndex:10] : @"" forKey:@"date"];
    [movie setObject:genre ? genre : @"" forKey:@"genre"];
    [movie setObject:length ? length : @"" forKey:@"length"];
    [movie setObject:page ? page : @"" forKey:@"page"];
    NSString *summary = TFString([[entry objectForKey:@"summary"] objectForKey:@"label"]);
    [movie setObject:summary ? summary : @"" forKey:@"summary"];
    NSString *director = TFString([[entry objectForKey:@"im:artist"] objectForKey:@"label"]);
    [movie setObject:director ? director : @"" forKey:@"director"];
    NSString *rights = TFString([[entry objectForKey:@"rights"] objectForKey:@"label"]);
    [movie setObject:rights ? TFStudio(rights) : @"" forKey:@"studio"];
    return movie;
}

static NSArray *TFMoviesFromFeed(id feed, NSString *genre) {
    NSMutableArray *movies = [NSMutableArray array];
    for (id entry in TFArray([TFDict([TFDict(feed) objectForKey:@"feed"]) objectForKey:@"entry"])) {
        NSDictionary *movie = TFDict(entry) ? TFMovieFromFeed(entry, genre) : nil;
        if (movie) [movies addObject:movie];
    }
    return movies;
}

static NSString *TFCachePath(void) {
    NSString *dir = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES) lastObject];
    return [dir stringByAppendingPathComponent:@"TrailersFix.plist"];
}

static NSDictionary *TFMovieFromLookup(NSDictionary *r);

// Details of any number of movies by id, 100 per request
static NSArray *TFLookup(NSArray *ids) {
    NSMutableArray *movies = [NSMutableArray array];
    for (NSUInteger i = 0; i < ids.count; i += 100) {
        NSArray *part = [ids subarrayWithRange:NSMakeRange(i, MIN(ids.count - i, 100u))];
        id answer = TFLoad([NSString stringWithFormat:@"https://itunes.apple.com/lookup?id=%@&country=us", [part componentsJoinedByString:@","]]);
        for (id r in TFArray([TFDict(answer) objectForKey:@"results"])) {
            NSDictionary *movie = TFDict(r) ? TFMovieFromLookup(r) : nil;
            if (movie) [movies addObject:movie];
        }
    }
    return movies;
}

static BOOL TFIsNumber(NSString *text) {
    return text.length && [text rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location == NSNotFound;
}

static NSArray *TFNewMovies(void) {
    NSMutableArray *ids = [NSMutableArray array];
    for (id value in TFArray([TFDict(TFLoad(NEW_MOVIES)) objectForKey:@"ids"])) {
        NSString *uid = TFString(value);
        if (TFIsNumber(uid) && uid.length < 16 && ids.count < 200) [ids addObject:uid];
    }
    return TFLookup(ids);
}

// {"top": top movies in chart order, "all": every movie once}. Loads all genres at once and keeps
// them for a few hours; without a network the old copy is still good.
static NSDictionary *TFCatalog(void) {
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    static NSDictionary *catalog = nil;
    static NSTimeInterval lastTry = 0;
    pthread_mutex_lock(&lock);
    if (!catalog) catalog = [[NSDictionary alloc] initWithContentsOfFile:TFCachePath()];
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSTimeInterval age = now - [[catalog objectForKey:@"time"] doubleValue];
    // after a failed refresh do not make every tab wait for the timeout again
    if ((!catalog || age > MAX_AGE || age < 0) && (!catalog || now - lastTry > 60)) {
        lastTry = now;
        NSDictionary *genres = TFGenres();
        NSArray *ids = [[[[NSArray arrayWithObject:@""] arrayByAddingObjectsFromArray:
            [[genres allKeys] sortedArrayUsingSelector:@selector(compare:)]]
            arrayByAddingObjectsFromArray:TFMoreGenres()] arrayByAddingObject:@"new"];
        NSUInteger count = ids.count;
        NSArray **results = calloc(count, sizeof(NSArray *));
        dispatch_apply(count, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^(size_t i) {
            NSAutoreleasePool *pool = [NSAutoreleasePool new];
            NSString *gid = [ids objectAtIndex:i];
            if ([gid isEqualToString:@"new"]) {
                results[i] = [TFNewMovies() retain];
                [pool drain];
                return;
            }
            NSString *address = gid.length ? [FEED stringByAppendingFormat:@"genre=%@/json", gid] : [FEED stringByAppendingString:@"json"];
            results[i] = [TFMoviesFromFeed(TFLoad(address), [genres objectForKey:gid]) retain];
            [pool drain];
        });
        NSMutableArray *all = [NSMutableArray array];
        NSMutableSet *seen = [NSMutableSet set];
        for (NSUInteger i = 0; i < count; i++) {
            for (NSDictionary *movie in results[i]) {
                if ([seen containsObject:[movie objectForKey:@"id"]]) continue;
                [seen addObject:[movie objectForKey:@"id"]];
                [all addObject:movie];
            }
        }
        if ([results[0] count]) {
            NSDictionary *fresh = [NSDictionary dictionaryWithObjectsAndKeys:
                results[0], @"top", all, @"all", [NSNumber numberWithDouble:now], @"time", nil];
            [catalog release];
            catalog = [fresh retain];
            [catalog writeToFile:TFCachePath() atomically:YES];
        }
        for (NSUInteger i = 0; i < count; i++) [results[i] release];
        free(results);
        TFLog(@"catalog: %lu movies in %.1f s", (unsigned long)all.count, [[NSDate date] timeIntervalSince1970] - now);
    }
    NSDictionary *result = [[catalog retain] autorelease];
    pthread_mutex_unlock(&lock);
    return result;
}

static NSDictionary *TFFind(NSString *uid) {
    for (NSDictionary *movie in [TFCatalog() objectForKey:@"all"])
        if ([[movie objectForKey:@"id"] isEqualToString:uid]) return movie;
    return nil;
}

// MARK: - Old formats

// One poster in a list. keywords: only search looks at them
static NSDictionary *TFThumb(NSDictionary *movie, NSString *keywords) {
    NSString *art = [movie objectForKey:@"art"], *genre = [movie objectForKey:@"genre"];
    return [NSDictionary dictionaryWithObjectsAndKeys:
        [movie objectForKey:@"id"], @"id", [movie objectForKey:@"title"], @"title",
        TFArtwork(art, @"268x400bb"), @"poster", TFArtwork(art, @"536x800bb"), @"large_poster",
        genre.length ? [NSArray arrayWithObject:genre] : [NSArray array], @"genre",
        [movie objectForKey:@"date"], @"dateAdded", [movie objectForKey:@"date"], @"releasedate",
        keywords ? keywords : @"", @"keywords", nil];
}

static NSArray *TFThumbs(NSArray *movies, NSUInteger limit) {
    NSMutableArray *thumbs = [NSMutableArray array];
    for (NSDictionary *movie in movies) {
        if (thumbs.count == limit) break;
        [thumbs addObject:TFThumb(movie, nil)];
    }
    return thumbs;
}

static NSString *TFNewest(void) {
    NSArray *movies = [[TFCatalog() objectForKey:@"all"] sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
        return [[b objectForKey:@"date"] compare:[a objectForKey:@"date"]];
    }];
    return movies.count ? TFJSON(TFThumbs(movies, 100)) : nil;
}

static NSString *TFAllGenres(void) {
    NSArray *movies = [TFCatalog() objectForKey:@"all"];
    return movies.count ? TFJSON(TFThumbs(movies, NSUIntegerMax)) : nil;
}

// Posters with rating and running time. Those are not in the feeds, one lookup has them for all
static NSArray *TFDetailedThumbs(NSArray *movies) {
    NSMutableDictionary *details = [NSMutableDictionary dictionary];
    NSArray *ids = [movies valueForKey:@"id"];
    for (NSDictionary *movie in TFLookup(ids)) [details setObject:movie forKey:[movie objectForKey:@"id"]];

    NSMutableArray *list = [NSMutableArray array];
    for (NSDictionary *movie in movies) {
        NSMutableDictionary *thumb = [NSMutableDictionary dictionaryWithDictionary:TFThumb(movie, nil)];
        NSDictionary *more = [details objectForKey:[movie objectForKey:@"id"]];
        [thumb setObject:[thumb objectForKey:@"genre"] forKey:@"genres"]; // the calendar calls it that
        [thumb setObject:[more objectForKey:@"rating"] ? [more objectForKey:@"rating"] : @"" forKey:@"rating"];
        [thumb setObject:[more objectForKey:@"minutes"] ? [more objectForKey:@"minutes"] : @"" forKey:@"runtime"];
        [thumb setObject:[NSNumber numberWithBool:NO] forKey:@"showtimes"];
        [list addObject:thumb];
    }
    return list;
}

// 1.2.3 shows any section under its name. 1.3 has four fixed lists, only the first one is used (see TFChartsLoad).
static NSString *TFTop25(BOOL v13) {
    NSArray *top = [TFCatalog() objectForKey:@"top"];
    if (!top.count) return nil;
    NSDictionary *section = [NSDictionary dictionaryWithObjectsAndKeys:
        v13 ? @"Most Popular Trailers" : @"Top Movies on iTunes", @"category", v13 ? TFDetailedThumbs([top subarrayWithRange:NSMakeRange(0, MIN(top.count, 25u))]) : TFThumbs(top, 25), @"thumbnails", nil];
    return TFJSON([NSDictionary dictionaryWithObject:[NSArray arrayWithObject:section] forKey:@"items"]);
}

// The banner on the Trailers tab, 320 x 135 points. offset is how far the app slides to the next one.
// It halves all three numbers on retina screens, so those get pixels.
static NSArray *TFBannerItems(int scale) {
    NSMutableArray *items = [NSMutableArray array];
    for (NSDictionary *movie in [TFCatalog() objectForKey:@"top"]) {
        if (items.count == 5) break;
        [items addObject:[NSDictionary dictionaryWithObjectsAndKeys:
            [NSNumber numberWithInt:(int)items.count + 1], @"order",
            [movie objectForKey:@"id"], @"movieID", [movie objectForKey:@"title"], @"movieTitle",
            TFArtwork([movie objectForKey:@"art"], @"640x270fa"), @"image",
            [NSNumber numberWithInt:320 * scale], @"width", [NSNumber numberWithInt:135 * scale], @"height",
            [NSNumber numberWithInt:320 * scale], @"offset",
            [NSNumber numberWithDouble:0.5], @"transitionDuration", [NSNumber numberWithDouble:5], @"holdDuration", nil]];
    }
    return items;
}

static NSString *TFBanner(void) {
    NSArray *normal = TFBannerItems(1);
    if (!normal.count) return nil;
    return TFJSON([NSDictionary dictionaryWithObjectsAndKeys:normal, @"iPhone", TFBannerItems(2), @"iPhoneRetina", nil]);
}

// A movie of the search/lookup API in our own format
static NSDictionary *TFMovieFromLookup(NSDictionary *r) {
    NSString *uid = TFString([r objectForKey:@"trackId"]), *title = TFString([r objectForKey:@"trackName"]);
    NSString *art = TFString([r objectForKey:@"artworkUrl100"]), *video = TFString([r objectForKey:@"previewUrl"]);
    if (![TFString([r objectForKey:@"kind"]) isEqualToString:@"feature-movie"] || !uid || !title || !art || !video) return nil;
    NSString *genre = TFString([r objectForKey:@"primaryGenreName"]), *date = TFString([r objectForKey:@"releaseDate"]);
    if ([genre isEqualToString:@"Kids & Family"]) genre = @"Family";
    else if ([genre isEqualToString:@"Musicals"]) genre = @"Musical";
    else if ([genre isEqualToString:@"Sci-Fi & Fantasy"]) genre = @"Science Fiction";
    else genre = [genre stringByReplacingOccurrencesOfString:@"&" withString:@"and"];
    NSMutableDictionary *movie = [NSMutableDictionary dictionaryWithObjectsAndKeys:
        uid, @"id", title, @"title", art, @"art", video, @"video", nil];
    [movie setObject:genre ? genre : @"" forKey:@"genre"];
    [movie setObject:date.length >= 10 ? [date substringToIndex:10] : @"" forKey:@"date"];
    NSArray *keys = [NSArray arrayWithObjects:@"summary", @"longDescription", @"director", @"artistName",
        @"page", @"trackViewUrl", @"rating", @"contentAdvisoryRating", nil];
    for (NSUInteger i = 0; i < keys.count; i += 2) {
        NSString *value = TFString([r objectForKey:[keys objectAtIndex:i + 1]]);
        if (value) [movie setObject:value forKey:[keys objectAtIndex:i]];
    }
    int minutes = [TFString([r objectForKey:@"trackTimeMillis"]) longLongValue] / 60000;
    if (minutes > 0) [movie setObject:[NSString stringWithFormat:@"%d", minutes] forKey:@"minutes"];
    return movie;
}

// Movies by the day they came to theaters. The app shows the last 26 weeks, starts a new section
// for every date and reads the list backwards, so newest first.
static NSString *TFCalendar(void) {
    NSArray *all = [TFCatalog() objectForKey:@"all"];
    if (!all.count) return nil;
    NSDateFormatter *formatter = [[NSDateFormatter new] autorelease];
    [formatter setLocale:[[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"] autorelease]];
    [formatter setDateFormat:@"yyyy-MM-dd"];
    NSString *oldest = [formatter stringFromDate:[NSDate dateWithTimeIntervalSinceNow:-200 * 86400.0]];
    NSMutableArray *movies = [NSMutableArray array];
    for (NSDictionary *movie in all)
        if ([[movie objectForKey:@"date"] compare:oldest] == NSOrderedDescending) [movies addObject:movie];
    [movies sortUsingComparator:^NSComparisonResult(id a, id b) {
        return [[b objectForKey:@"date"] compare:[a objectForKey:@"date"]];
    }];

    NSArray *list = TFDetailedThumbs(movies);
    TFLog(@"calendar: %lu movies", (unsigned long)list.count);
    return TFJSON(list);
}

static NSArray *TFWords(NSString *text) {
    NSMutableArray *words = [NSMutableArray array];
    NSString *plain = [[text lowercaseString] stringByReplacingOccurrencesOfString:@"'" withString:@""];
    for (NSString *word in [plain componentsSeparatedByCharactersInSet:[[NSCharacterSet alphanumericCharacterSet] invertedSet]])
        if (word.length) [words addObject:word];
    return words;
}

// every search word starts a word of the title or the director's name
static BOOL TFMatches(NSDictionary *movie, NSArray *query) {
    NSArray *words = TFWords([NSString stringWithFormat:@"%@ %@", [movie objectForKey:@"title"], [movie objectForKey:@"director"]]);
    for (NSString *q in query) {
        BOOL hit = NO;
        for (NSString *word in words) if ([word hasPrefix:q]) { hit = YES; break; }
        if (!hit) return NO;
    }
    return query.count > 0;
}

static NSString *TFSearch(NSString *text) {
    NSArray *query = TFWords(text);
    if (!query.count) return @"[]";
    NSMutableArray *found = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSMutableArray *candidates = [NSMutableArray arrayWithArray:[TFCatalog() objectForKey:@"all"]];
    // media=movie finds nothing any more, media=all still has movies in it
    NSString *term = [query componentsJoinedByString:@" "];
    NSString *escaped = [(NSString *)CFURLCreateStringByAddingPercentEscapes(NULL, (CFStringRef)term, NULL,
        CFSTR("&=+?/#"), kCFStringEncodingUTF8) autorelease];
    id answer = TFLoad([NSString stringWithFormat:@"https://itunes.apple.com/search?term=%@&media=all&country=us&limit=100", escaped]);
    for (id r in TFArray([TFDict(answer) objectForKey:@"results"])) {
        NSDictionary *movie = TFDict(r) ? TFMovieFromLookup(r) : nil;
        if (movie) [candidates addObject:movie];
    }
    // the app compares its own search words with "keywords", with and without spaces
    NSString *keywords = [[query arrayByAddingObject:[query componentsJoinedByString:@""]] componentsJoinedByString:@","];
    keywords = [keywords stringByAppendingFormat:@",%@", [[text lowercaseString] stringByReplacingOccurrencesOfString:@" " withString:@""]];
    for (NSDictionary *movie in candidates) {
        NSString *uid = [movie objectForKey:@"id"];
        if ([seen containsObject:uid] || !TFMatches(movie, query)) continue;
        [seen addObject:uid];
        [found insertObject:TFThumb(movie, keywords) atIndex:0]; // the app reads the list backwards
    }
    TFLog(@"search: %lu hits", (unsigned long)found.count);
    return TFJSON(found);
}

static NSString *TFMovie(NSString *uid) {
    NSMutableDictionary *movie = [NSMutableDictionary dictionary];
    NSDictionary *known = TFFind(uid);
    if (known) [movie addEntriesFromDictionary:known];
    id answer = TFLoad([NSString stringWithFormat:@"https://itunes.apple.com/lookup?id=%@&country=us", uid]);
    id first = [TFArray([TFDict(answer) objectForKey:@"results"]) lastObject];
    NSDictionary *looked = TFDict(first) ? TFMovieFromLookup(first) : nil;
    if (looked) {
        [movie addEntriesFromDictionary:looked];
        if ([[known objectForKey:@"genre"] length]) [movie setObject:[known objectForKey:@"genre"] forKey:@"genre"];
    }
    NSString *art = [movie objectForKey:@"art"], *video = TFPlain([movie objectForKey:@"video"]);
    if (!art || !video) return nil;

    NSMutableDictionary *trailer = [NSMutableDictionary dictionaryWithObjectsAndKeys:
        @"Trailer", @"name", TFArtwork(art, @"320x180fa"), @"thumbnail", nil];
    if ([[movie objectForKey:@"date"] length]) [trailer setObject:[movie objectForKey:@"date"] forKey:@"postdate"];
    int seconds = (int)([[movie objectForKey:@"length"] doubleValue] / 1000);
    [trailer setObject:seconds > 0 ? [NSString stringWithFormat:@"%d:%02d", seconds / 60, seconds % 60] : @"Not available" forKey:@"runtime"];
    NSMutableDictionary *videos = [NSMutableDictionary dictionary];
    for (NSString *device in [NSArray arrayWithObjects:@"iphone", @"iphone_retina", @"ipad", @"ipad_retina", nil])
        for (NSString *kind in [NSArray arrayWithObjects:@"wifi", @"ota", @"hd", nil])
            [videos setObject:video forKey:[NSString stringWithFormat:@"%@_%@", device, kind]];
    [trailer setObject:videos forKey:@"videoURLs"];

    NSString *genre = [movie objectForKey:@"genre"], *director = [movie objectForKey:@"director"];
    NSString *title = [movie objectForKey:@"title"], *page = [movie objectForKey:@"page"], *studio = [movie objectForKey:@"studio"];
    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithObjectsAndKeys:
        uid, @"id", title, @"title",
        genre.length ? [NSArray arrayWithObject:genre] : [NSArray array], @"genre",
        director.length ? [NSArray arrayWithObject:director] : [NSArray array], @"directors",
        [NSArray arrayWithObject:@"Not available"], @"actors", [NSArray array], @"writers", // iTunes has no cast
        [movie objectForKey:@"summary"] ? [movie objectForKey:@"summary"] : @"", @"description",
        studio ? studio : @"", @"studio",
        [NSString stringWithFormat:@"%@ - trailer", title], @"twitterMessage",
        [NSNumber numberWithBool:NO], @"showtimes", [NSNumber numberWithBool:NO], @"hasGallery",
        [NSArray array], @"iTunesFeaturedContent",
        [NSDictionary dictionaryWithObjectsAndKeys:
            TFArtwork(art, @"268x400bb"), @"poster", TFArtwork(art, @"536x800bb"), @"large_poster",
            TFArtwork(art, @"640x960bb"), @"xlarge_poster", TFArtwork(art, @"640x960bb"), @"source_poster", nil], @"posters",
        [NSArray arrayWithObject:trailer], @"trailers", nil];
    if (page.length) { [result setObject:page forKey:@"webURL"]; [result setObject:page forKey:@"iTunesURL"]; }
    if ([[movie objectForKey:@"date"] length]) [result setObject:[movie objectForKey:@"date"] forKey:@"releasedate"];
    if ([movie objectForKey:@"rating"]) [result setObject:[movie objectForKey:@"rating"] forKey:@"rating"];
    if ([movie objectForKey:@"minutes"]) [result setObject:[movie objectForKey:@"minutes"] forKey:@"runtime"];
    return TFJSON(result);
}

// MARK: - Hooks

// YES if we know the address; *result may still be nil when iTunes did not answer
static BOOL TFAnswer(NSString *address, NSString **result) {
    NSRange data = [address rangeOfString:@"/iosdata/"];
    *result = nil;
    if ([address rangeOfString:@"/trailers/feeds/rottentomatoes/"].location != NSNotFound) { *result = @""; return YES; }
    if (data.location == NSNotFound) return NO;
    NSString *file = [address lastPathComponent];
    if ([file isEqualToString:@"calendar-lite.json"]) *result = TFCalendar();
    else if ([file isEqualToString:@"just_added-lite.json"]) *result = TFNewest();
    else if ([file isEqualToString:@"genres-lite.json"]) *result = TFAllGenres();
    else if ([file isEqualToString:@"most_pop.json"]) *result = TFTop25([address rangeOfString:@"/v1/"].location != NSNotFound);
    else if ([file hasPrefix:@"featured_items_iphone"]) *result = TFBanner();
    else {
        NSString *uid = [file stringByDeletingPathExtension];
        if (!TFIsNumber(uid)) return NO;
        *result = TFMovie(uid);
    }
    return YES;
}

#ifndef TF_TEST
static id (*TFOrigReturn)(id, SEL, id, id, NSError **);
static id TFReturn(id self, SEL _cmd, id address, id message, NSError **error) {
    NSString *result = nil;
    BOOL ours = [address isKindOfClass:[NSString class]] && TFAnswer(address, &result);
    TFLog(@"app asks %@ -> %@", address, ours ? [NSString stringWithFormat:@"%lu chars", (unsigned long)result.length] : @"original");
    return ours ? result : TFOrigReturn(self, _cmd, address, message, error);
}

static id TFSearchHook(id self, SEL _cmd, id text) {
    return [text isKindOfClass:[NSString class]] ? TFSearch(text) : @"[]";
}

// The app keeps empty answers from the dead server as valid files. TrailersFix has its own cache.
static BOOL TFNoCachedFile(id self, SEL _cmd, id name) {
    return NO;
}

// "Exclusive" has no source any more
static void (*TFOrigSetTop)(id, SEL, id);
static void TFSetTop(id self, SEL _cmd, id filters) {
    TFOrigSetTop(self, _cmd, filters ? [NSArray arrayWithObject:@"All"] : nil);
}

// MARK: - In Theaters

static UILabel *TFLabel(NSString *text, UIFont *font, UIColor *color, CGFloat width) {
    UILabel *label = [[[K("UILabel") alloc] initWithFrame:CGRectMake(0, 0, width, 0)] autorelease];
    label.text = text;
    label.font = font;
    label.textColor = color;
    label.backgroundColor = [K("UIColor") clearColor];
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    CGFloat height = [label sizeThatFits:CGSizeMake(width, 1000)].height;
    label.frame = CGRectMake(0, 0, width, height);
    return label;
}

// "In Theaters is not available." and why, in the middle of the view
static void TFNotice(UIView *view, UIColor *background, UIFont *font, UIColor *color, UIFont *smallFont, UIColor *smallColor) {
    UIView *page = [[[K("UIView") alloc] initWithFrame:view.bounds] autorelease];
    page.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    page.backgroundColor = background;
    [view addSubview:page];

    CGFloat width = 280, gap = 8;
    UILabel *head = TFLabel(@"In Theaters is not available.", font, color, width);
    UILabel *why = TFLabel(@"Apple no longer provides theaters and showtimes for this app.", smallFont, smallColor, width);
    CGFloat height = head.frame.size.height + gap + why.frame.size.height;
    why.frame = CGRectMake(0, height - why.frame.size.height, width, why.frame.size.height);
    UIView *box = [[[K("UIView") alloc] initWithFrame:CGRectMake((int)((page.bounds.size.width - width) / 2),
        (int)((page.bounds.size.height - height) / 2), width, height)] autorelease];
    box.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin
        | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    [box addSubview:head];
    [box addSubview:why];
    [page addSubview:box];
}

static void TFPlainLoad(id self, SEL _cmd) {
    ((void (*)(id, SEL))class_getMethodImplementation(K("UIViewController"), _cmd))(self, _cmd);
}

// Instead of the theater finder. The original is not called, it would ask for the location and
// load from the dead server. 1.2.3: looks like "You have no favorite movies."
static void TFTheatersLoad(UIViewController *self, SEL _cmd) {
    TFPlainLoad(self, _cmd);
    self.title = @"In Theaters";
    // the same pictures the other tabs use
    BOOL tall = [[K("UIScreen") mainScreen] bounds].size.height > 480;
    UIImage *tile = [K("UIImage") imageNamed:tall ? @"BackgroundPortraitTile-iPad.png" : @"BackgroundTile.png"];
    TFNotice(self.view, [K("UIColor") colorWithPatternImage:tile],
        [K("UIFont") boldSystemFontOfSize:16], [K("UIColor") whiteColor],
        [K("UIFont") systemFontOfSize:14], [K("UIColor") lightGrayColor]);
}

// The same for 1.3, black and flat
static void TFTheatersLoad13(UIViewController *self, SEL _cmd) {
    TFPlainLoad(self, _cmd);
    self.navigationItem.title = @"In Theaters";
    UIColor *grey = [K("UIColor") colorWithWhite:0.68 alpha:1];
    TFNotice(self.view, [K("UIColor") blackColor], [K("UIFont") systemFontOfSize:14], grey, [K("UIFont") systemFontOfSize:12], grey);
}

// Top Charts in 1.3 has Popular, Box Office, Rating and On iTunes. iTunes is the only source left,
// so there is one list without the switch.
static void TFChartsLoad(UIViewController *self, SEL _cmd) {
    ((void (*)(id, SEL))class_getMethodImplementation(class_getSuperclass(object_getClass(self)), _cmd))(self, _cmd);
    self.navigationItem.titleView = nil;
    self.navigationItem.title = @"Top Charts";
}

static void TFTheatersAppear(id self, SEL _cmd, BOOL animated) {
    ((void (*)(id, SEL, BOOL))class_getMethodImplementation(K("UIViewController"), _cmd))(self, _cmd, animated);
}

static IMP TFHook(const char *cls, SEL sel, IMP imp) {
    Method m = class_getInstanceMethod(objc_getClass(cls), sel);
    TFLog(@"hook %s %@: %d", cls, NSStringFromSelector(sel), m != NULL);
    return m ? method_setImplementation(m, imp) : NULL;
}

// For a method the class only inherits
static void TFAdd(const char *cls, SEL sel, IMP imp) {
    if (objc_getClass(cls)) class_addMethod(objc_getClass(cls), sel, imp, "v@:");
}

#ifdef DEBUG
// notifypost com.aronsz26.trailersfix.shot -> TrailersFix.png in tmp, for devices without a screenshot tool
static void TFShot(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef info) {
    void (*begin)(CGSize, BOOL, CGFloat) = dlsym(RTLD_DEFAULT, "UIGraphicsBeginImageContextWithOptions");
    UIImage *(*get)(void) = dlsym(RTLD_DEFAULT, "UIGraphicsGetImageFromCurrentImageContext");
    void (*end)(void) = dlsym(RTLD_DEFAULT, "UIGraphicsEndImageContext");
    NSData *(*png)(UIImage *) = dlsym(RTLD_DEFAULT, "UIImagePNGRepresentation");
    begin([[K("UIScreen") mainScreen] bounds].size, YES, 0);
    for (UIWindow *window in [[K("UIApplication") sharedApplication] windows])
        if (!window.hidden) [window drawViewHierarchyInRect:window.bounds afterScreenUpdates:NO];
    [png(get()) writeToFile:[NSTemporaryDirectory() stringByAppendingPathComponent:@"TrailersFix.png"] atomically:YES];
    end();
}
#endif

__attribute__((constructor)) static void TFStart(void) {
    NSAutoreleasePool *pool = [NSAutoreleasePool new];
#ifdef DEBUG
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, TFShot,
        CFSTR("com.aronsz26.trailersfix.shot"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
#endif
    TFOrigReturn = (id (*)(id, SEL, id, id, NSError **))TFHook("WebServicesAdaptor", @selector(returnStringFromURL:errorMessage:error:), (IMP)TFReturn);
    TFHook("WebServicesAdaptor", @selector(getThumbnailsSearch:), (IMP)TFSearchHook);
    TFHook("PersistentCacheManager", @selector(hasUpToDateCachedFile:), (IMP)TFNoCachedFile);
    TFOrigSetTop = (void (*)(id, SEL, id))TFHook("FilterInformation", @selector(setTopLevelFilters:), (IMP)TFSetTop);
    TFHook("InTheaterLeftViewController_iPhone", @selector(viewDidLoad), (IMP)TFTheatersLoad);
    TFHook("InTheaterLeftViewController_iPhone", @selector(viewWillAppear:), (IMP)TFTheatersAppear);
    TFAdd("InTheatersContainerViewController_iPhone", @selector(viewDidLoad), (IMP)TFTheatersLoad13);
    if (objc_getClass("InTheatersContainerViewController_iPhone")) // 1.2.3 has the charts class too
        TFAdd("MostPopularViewController_iPhone", @selector(viewDidLoad), (IMP)TFChartsLoad);
    [pool drain];
}
#endif
