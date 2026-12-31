# LowTide's website

One page of plain HTML, CSS and JavaScript. There's no build step and no library, and it loads nothing from other sites. Open `index.html` in a browser to see it.

## What's inside

| File | What it does |
| --- | --- |
| `index.html` | All the text |
| `style.css` | Colours, layout and small animations |
| `site.js` | Follows your scrolling, and makes the buttons work |
| `sea.js` | Draws the 3D sea, sand and glass with WebGL |
| `beach.js` | Builds the palms, crabs, shells, coconuts and gulls, and moves them |
| `sound.js` | Makes the sounds of the sea, the birds and everything you touch |
| `shapes.js` | The outlines of the glass letters and the map pieces |
| `images` | Pictures of the app with sample data, still pictures of the sea, and things that lie on the sand |
| `fonts` | SN Pro, under the [SIL Open Font License](fonts/OFL.txt) |

## Put it online

There's no build step, so any host for static pages works. On Cloudflare Pages:

1. In the dashboard, open **Workers & Pages** and choose **Create application**. Continue to Pages, and choose **Import an existing Git repository**.
2. Pick this repository. Leave the build command empty, and enter `website` as the build output directory.
3. Choose **Save and Deploy**. After that, every push to `main` updates the page.
4. In `index.html`, change `images/share.jpg` to its full address, for example `https://example.com/images/share.jpg`. Without that, apps can't show the picture next to a shared link.

Leave visitor statistics off, because the page promises that it has no trackers.

The download button always leads to the newest release on GitHub. The file there has to be called `LowTide.dmg`, which is what `scripts/release.sh` makes.

## When you change it

- Pictures of the app only show sample data, and drawn icons instead of the icons of other apps. Please keep it that way.
- The page has to work without 3D. It shows still pictures if WebGL is missing or too slow, and all of its text if JavaScript is off.
- With Reduce Motion on, the story is a few still scenes that fade into each other, and the crabs stand still.
- Sound is off until someone turns it on, and it pauses when the tab is hidden. All of it is calculated in `sound.js`, so there are no recordings and no licenses to look after.
- On a tall screen, `site.js` measures where the words leave sand free, and the crabs stay there. If you make a headline longer, they move over by themselves.
- The numbers in the story come from the app's sample data. They're in `site.js`, `sea.js` and `shapes.js`.
- The list of features follows [docs/FEATURES.md](../docs/FEATURES.md).
