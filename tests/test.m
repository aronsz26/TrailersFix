// Mac test: runs the real conversion against the live iTunes feeds and checks every field the app reads.
#define TF_TEST 1
#import "../TrailersFix.m"
static int bad = 0;
#define CHECK(c, ...) do { if (!(c)) { bad++; printf("FAIL %s: ", #c); printf("%s\n", [[NSString stringWithFormat:__VA_ARGS__] UTF8String]); } } while (0)
static id Ask(NSString *path) {
    NSString *s = nil;
    BOOL ours = TFAnswer([@"http://trailers.apple.com" stringByAppendingString:path], &s);
    CHECK(ours && s.length > 100, @"%@ %lu", path, (unsigned long)s.length);
    return s ? [NSJSONSerialization JSONObjectWithData:[s dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL] : nil;
}
static void Thumbs(NSArray *list, NSString *name) {
    for (NSDictionary *t in list) {
        CHECK([[t objectForKey:@"id"] isKindOfClass:[NSString class]], @"%@", t);
        CHECK([[t objectForKey:@"title"] length], @"%@", t);
        CHECK([[t objectForKey:@"poster"] hasPrefix:@"http://"] && [NSURL URLWithString:[t objectForKey:@"poster"]], @"%@", t);
        CHECK([[t objectForKey:@"dateAdded"] length] == 10, @"%@", t);
    }
    printf("%-10s %lu, first: %s\n", [name UTF8String], (unsigned long)list.count, [[[list objectAtIndex:0] objectForKey:@"title"] UTF8String]);
}
int main(int argc, char **argv) {
    @autoreleasepool {
        [[NSFileManager defaultManager] removeItemAtPath:TFCachePath() error:NULL];
        CHECK(!TFLoad(@"https://self-signed.badssl.com/"), @"self-signed");
        NSDate *t0 = [NSDate date];
        NSArray *newest = Ask(@"/iosdata/trailers/just_added-lite.json");
        printf("catalog in %.1f s\n", -[t0 timeIntervalSinceNow]);
        CHECK(newest.count == 100, @"%lu", (unsigned long)newest.count); Thumbs(newest, @"newest");
        NSArray *genres = Ask(@"/iosdata/trailers/genres-lite.json"); Thumbs(genres, @"genres");
        for (NSString *g in @[@"Thriller", @"Drama", @"Action and Adventure", @"Comedy", @"Documentary", @"Family", @"Romance", @"Musical", @"Horror"]) {
            NSUInteger n = 0; for (NSDictionary *t in genres) n += [[t objectForKey:@"genre"] containsObject:g];
            CHECK(n >= 20, @"%@ %lu", g, (unsigned long)n); printf("  %s %lu\n", [g UTF8String], (unsigned long)n);
        }
        NSArray *top = [[[Ask(@"/iosdata/popular/most_pop.json") objectForKey:@"items"] objectAtIndex:0] objectForKey:@"thumbnails"];
        CHECK(top.count == 25, @"%lu", (unsigned long)top.count); Thumbs(top, @"top");
        NSDictionary *charts = [[Ask(@"/iosdata/v1/popular/most_pop.json") objectForKey:@"items"] objectAtIndex:0];
        CHECK([[charts objectForKey:@"category"] isEqual:@"Most Popular Trailers"] && [[charts objectForKey:@"thumbnails"] count] == 25, @"%@", charts);
        NSUInteger known = 0; for (NSDictionary *t in [charts objectForKey:@"thumbnails"]) known += [[t objectForKey:@"rating"] length] > 0;
        CHECK(known >= 20, @"%lu", (unsigned long)known);
        NSArray *banner = [Ask(@"/iosdata/promos/featured_items_iphone_retina.json") objectForKey:@"iPhoneRetina"];
        CHECK(banner.count == 5, @"%@", banner);
        for (NSDictionary *b in banner) // retina wants pixels, the app halves them
            CHECK([[b objectForKey:@"offset"] intValue] == 640 && [[b objectForKey:@"width"] intValue] == 640 && [[b objectForKey:@"height"] intValue] == 270, @"%@", b);
        NSArray *calendar = Ask(@"/iosdata/trailers/calendar-lite.json"); Thumbs(calendar, @"calendar");
        CHECK(calendar.count >= 40, @"%lu", (unsigned long)calendar.count);
        NSUInteger rated = 0, timed = 0; NSString *last = @"9999"; NSCountedSet *days = [NSCountedSet set];
        for (NSDictionary *t in calendar) {
            NSString *day = [t objectForKey:@"releasedate"];
            CHECK([day compare:last] != NSOrderedDescending, @"order %@ %@", last, day); last = day; [days addObject:[day substringToIndex:7]];
            for (NSString *k in @[@"rating", @"runtime"]) CHECK([[t objectForKey:k] isKindOfClass:[NSString class]], @"%@", t);
            CHECK([[t objectForKey:@"genres"] isKindOfClass:[NSArray class]], @"%@", t);
            rated += [[t objectForKey:@"rating"] length] > 0; timed += [[t objectForKey:@"runtime"] intValue] > 0;
        }
        CHECK(rated > calendar.count / 2 && timed > calendar.count / 2, @"%lu %lu", (unsigned long)rated, (unsigned long)timed);
        printf("  rated %lu, timed %lu, oldest %s\n", (unsigned long)rated, (unsigned long)timed, [last UTF8String]);
        for (NSString *m in [[days allObjects] sortedArrayUsingSelector:@selector(compare:)]) printf("  %s %lu\n", [m UTF8String], (unsigned long)[days countForObject:m]);
        NSMutableArray *ids = [NSMutableArray array];
        for (NSUInteger i = 0; i < 6; i++) [ids addObject:[[top objectAtIndex:i] objectForKey:@"id"]];
        for (NSUInteger i = 0; i < 6; i++) [ids addObject:[[genres objectAtIndex:genres.count - 1 - i * 90] objectForKey:@"id"]];
        for (NSString *uid in ids) {
            NSDictionary *m = Ask([NSString stringWithFormat:@"/iosdata/trailers/%@.json", uid]);
            NSDictionary *tr = [[m objectForKey:@"trailers"] objectAtIndex:0];
            CHECK([[m objectForKey:@"id"] isEqual:uid], @"%@", m);
            CHECK([[m objectForKey:@"description"] length] > 20, @"%@", m);
            CHECK([[[tr objectForKey:@"videoURLs"] objectForKey:@"iphone_retina_wifi"] hasSuffix:@".m4v"], @"%@", tr);
            CHECK([[[tr objectForKey:@"videoURLs"] objectForKey:@"iphone_retina_wifi"] hasPrefix:@"http://"], @"%@", tr);
            printf("  %s | %s | %s | %s min | %s | %s | trailer %s\n", [[m objectForKey:@"title"] UTF8String], [[m objectForKey:@"releasedate"] UTF8String],
                [[m objectForKey:@"rating"] UTF8String], [[m objectForKey:@"runtime"] UTF8String], [[m objectForKey:@"studio"] UTF8String],
                [[[m objectForKey:@"directors"] lastObject] UTF8String], [[tr objectForKey:@"runtime"] UTF8String]);
        }
        for (NSString *q in @[@"batman", @"the odyssey", @"harry potter", @"Schindler's", @"nolan", @"xqzzyw"]) {
            NSArray *hits = [NSJSONSerialization JSONObjectWithData:[TFSearch(q) dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
            printf("search %s: %lu, %s\n", [q UTF8String], (unsigned long)hits.count, [[[hits lastObject] objectForKey:@"title"] UTF8String]);
            CHECK([q isEqualToString:@"xqzzyw"] ? hits.count == 0 : hits.count > 0, @"%@", q);
        }
        NSString *s = nil;
        CHECK(!TFAnswer(@"http://trailers.apple.com/trailers/global/scripts/showtimes.theaters.php?x=1", &s), @"showtimes");
        for (NSString *r in @[@"© 2026 Lions Gate Entertainment Inc. All Rights Reserved.", @"© 2002 Columbia Pictures Industries, Inc. All Rights Reserved.", @"(C) 1999 Warner Bros.", @"© 1994, 2008 Universal", @""])
            printf("studio [%s]\n", [TFStudio(r) UTF8String]);
        printf(bad ? "%d FAILED\n" : "all ok\n", bad);
    }
    return bad != 0;
}
