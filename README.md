# EDP Mail Translator

A free Mac app from [Euro Digital Partners](https://www.eurodigitalpartners.com/?utm_source=github&utm_medium=readme) that opens an English translation beside Apple Mail whenever an email isn't in English. Czech, and every language [DeepL](https://www.deepl.com) supports.

- Opens a drawer only for foreign-language email; closes for English
- Translates whole conversations, keeps links and formatting
- Remembers translations on your Mac for 90 days (saves your DeepL allowance)
- Docks to the left or right of Mail; Mail makes room and returns to its size
- Uses **your own** DeepL API key (the free plan is enough for everyday use)

**Requires:** macOS 14 or later · Intel or Apple silicon · a free [DeepL API key](https://www.deepl.com/pro-api)

## Install

The app isn't signed by Apple yet. Until it is, pick one of these.

### Option A: build it on your Mac (recommended, about two minutes)

Open **Terminal** and paste:

```bash
curl -fsSL https://raw.githubusercontent.com/sizzlereal/edp-mail-translator/main/install.sh | bash
```

If macOS offers to install the command line developer tools, accept, wait for it to finish, then run the command again. Because your Mac builds the app itself, macOS shows no security warning. You can read [`install.sh`](install.sh) first; it is short.

### Option B: download the app

1. Download **EDP-Mail-Translator.zip** from [Releases](../../releases/latest) and unzip it.
2. Drag **EDP Mail Translator** to your Applications folder.
3. **macOS 14:** Control-click the app → **Open** → **Open**.
   **macOS 15 or later:** double-click it once, then open **System Settings → Privacy & Security** and click **Open Anyway**.

macOS shows the warning only because the app isn't signed yet.

## Set up (once)

1. Paste your DeepL API key in the window that opens.
2. When macOS asks whether the app may control Mail, choose **Allow**. This is how it reads the email you've selected.
3. Optional: tick **Open at login**.

Then click an email that isn't in English in Apple Mail.

## Privacy

- English email never leaves your Mac. Language detection runs on-device.
- Only the text of a foreign-language email you open is sent to DeepL, with your own key.
- No accounts and no analytics in the app.
- Saved translations and settings live in `~/Library/Application Support/Mail Translator`.

See the [Euro Digital Partners privacy policy](https://www.eurodigitalpartners.com/privacy-policy-2/).

## Remove

Quit the app, delete it from Applications (or `~/Applications`), and delete the `Mail Translator` folder in `~/Library/Application Support` to erase saved translations and the stored key.

## Build from source

```bash
git clone https://github.com/sizzlereal/edp-mail-translator.git
cd edp-mail-translator
./build.sh        # needs Xcode or the command line tools; makes build/EDP Mail Translator.app
```

## Support

Free to use. If it saves you time, you can [buy me a coffee](https://www.buymeacoffee.com/actorshelper).

---

© Euro Digital Partners, LLC · 2734 W Adirondack Ave., Flagstaff, AZ 86001
Not affiliated with or endorsed by Apple or DeepL. Apple, Mac and Mail are trademarks of Apple Inc. DeepL is a trademark of DeepL SE.
Machine translation can be wrong: check anything that matters.
