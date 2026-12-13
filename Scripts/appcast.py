"""Adds a version to the Sparkle feed, newest first.
usage: appcast.py <appcast.xml> <version> <notes> <dmg url> "<sign_update output>"
"""
import html, os, sys
from email.utils import formatdate

path, version, notes, url, sig = sys.argv[1:6]
item = f"""    <item>
      <title>Am Saber {html.escape(version)}</title>
      <pubDate>{formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{html.escape(version)}</sparkle:version>
      <sparkle:shortVersionString>{html.escape(version)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <description><![CDATA[<p>{html.escape(notes)}</p>]]></description>
      <enclosure url="{html.escape(url)}" {sig.strip()} type="application/octet-stream"/>
    </item>
"""
head = """<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Am Saber</title>
    <link>https://amsaber.kairotechlabs.com/appcast.xml</link>
"""
tail = "  </channel>\n</rss>\n"
body = open(path).read() if os.path.exists(path) else head + tail
marker = "    <item>"
i = body.find(marker)
body = body[:i] + item + body[i:] if i >= 0 else body.replace(tail, item + tail)
open(path, "w").write(body)
