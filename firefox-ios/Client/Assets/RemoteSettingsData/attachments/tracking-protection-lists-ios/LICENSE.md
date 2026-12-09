# Licences of the lists in this folder

These are data files, not code. They ship under their own licences, separate from the MPL-2.0 code
of Totus. See also THIRD_PARTY_NOTICES.md at the repository root.

## disconnect-block-*.json (shipped in the app)

Tracker lists by [Disconnect](https://github.com/disconnectme/disconnect-tracking-protection),
converted to WebKit content blocking rules by
[shavar-prod-lists](https://github.com/mozilla-services/shavar-prod-lists).

Copyright 2010-2026 Disconnect, Inc. Licensed under the
[Creative Commons Attribution-NonCommercial-ShareAlike 4.0 International License](https://creativecommons.org/licenses/by-nc-sa/4.0/).
The licence does not cover any Disconnect logos or marks. Commercial use needs a separate licence
from Disconnect, or a replacement list.

Totus does not update these files at runtime. Before releases, `scripts/totus/update_block_lists.py`
downloads the current versions from Remote Settings.

## ad-block.json (upstream's copy, not shipped in the app)

[EasyList](https://easylist.to/), dual licensed under the GNU General Public License version 3 or
later and Creative Commons Attribution-ShareAlike 3.0 Unported or later. See
`firefox-ios/Client/Assets/About/LicenseFiles/EasyList.txt`.

Totus ships its own copy, kept with its licence in `firefox-ios/Client/Totus/BlockLists/EasyList`.
