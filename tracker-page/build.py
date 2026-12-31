# Puts the pixel art and your own Notion table into the page. Run from the repo root:
#   python3 tracker-page/build.py DATA_SOURCE_ID TABLE_LINK
import base64, sys
if len(sys.argv) != 3: sys.exit("Usage: python3 tracker-page/build.py DATA_SOURCE_ID TABLE_LINK")
page = open("tracker-page/source.html").read()
for name in ("idle", "sled", "celebrate"):
    art = base64.b64encode(open(f"art/{name}.png", "rb").read()).decode()
    page = page.replace(f'"@{name}"', f'"data:image/png;base64,{art}"')
page = page.replace("YOUR_DATA_SOURCE_ID", sys.argv[1]).replace("YOUR_NOTION_TABLE_LINK", sys.argv[2])
open("tracker-page/index.html", "w").write(page)
print("Wrote tracker-page/index.html")
