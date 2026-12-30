# TrailersFix

Makes Apple's iTunes Movie Trailers app work again on jailbroken iPhones and iPods with iOS 5 to 10.

| iOS | App version |
| --- | --- |
| 5 and 6 | 1.2.3 |
| 7 to 10 | 1.3 |

## What it fixes

Apple turned off the server behind the app, so every tab stayed empty. TrailersFix gives the app its movies from Apple's public iTunes feeds instead. It works without an extra server. Big new movies that are in no iTunes chart come from a small list of iTunes ids on classicproject.app.

- **Trailers**: posters, genres and the banner at the top are back, and trailers play again.
- **Top Charts**: the top 25 movies on iTunes.
- **Calendar**: movies of the last six months by the day they came to theaters.
- **Search and movie pages**: description, rating, genre, director and running time.
- **Certificates**: iTunes uses a certificate that older iOS versions do not know. The tweak brings it along for its own requests and changes nothing else on the device.

## Known limitations

- In Theaters only shows a notice, because there is no source for theaters and showtimes.
- Only movies with a trailer on iTunes can be shown, so some new and upcoming ones are missing. The cast is not available.
- iPad is not supported.

## Installation

Install the .deb from [Releases](https://github.com/aronsz26/TrailersFix/releases/latest). Needs Cydia Substrate and the Trailers app, which is not included.

## License

© 2026 aronsz26 / Classic Project. All rights reserved. You can read the code, but not copy, change or redistribute it, see [LICENSE](LICENSE). Not affiliated with Apple.
