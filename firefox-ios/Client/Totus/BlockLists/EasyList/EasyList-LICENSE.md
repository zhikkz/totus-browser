# EasyList ad-block rules

`ad-block.json` in this folder is data, not code. It ships inside the Totus app under its own licence,
separate from the MPL-2.0 code of Totus. See also THIRD_PARTY_NOTICES.md at the repository root.

## Source

The filter rules come from [EasyList](https://easylist.to/), by the EasyList authors. Their source is the
[EasyList repository](https://github.com/easylist/easylist). Mozilla converts them into WebKit content
blocking rules and publishes the result as the `ad-block` record of the `tracking-protection-lists-ios`
Remote Settings collection, from which `scripts/totus/update_block_lists.py` downloads this file.

Totus does not change the file. Before compiling it, the app appends one rule that stops blocking on the
sites the user has turned protection off for. The app never downloads the list at runtime; it is updated
with Totus releases.

## Licence

Attribution: The EasyList authors (https://easylist.to/).

EasyList is dual licensed under the
[GNU General Public License version 3](https://www.gnu.org/licenses/gpl-3.0.html) or (at your option)
any later version, and
[Creative Commons Attribution-ShareAlike 3.0 Unported](https://creativecommons.org/licenses/by-sa/3.0/)
or (at your option) any later version. You may use and/or modify this file as permitted by either licence.

The EasyList repository's licence statement, as published by the EasyList authors:

> Unless otherwise noted, the contents of the EasyList repository
> (https://github.com/easylist/easylist) is dual licensed under the GNU General
> Public License version 3 of the License, or (at your option) any later version,
> and Creative Commons Attribution-ShareAlike 3.0 Unported, or (at your option)
> any later version.
>
> You may use and/or modify the files as permitted by either licence; if
> required, "The EasyList authors (https://easylist.to/)" should be attributed
> as the source of the material. All relevant licence files are included in the
> repository.
>
> Please be aware that files hosted externally and referenced in the repository,
> including but not limited to subscriptions other than EasyList, EasyPrivacy,
> EasyList Germany and EasyList Italy, may be available under other conditions;
> permission must be granted by the respective copyright holders to authorise
> the use of their material.
