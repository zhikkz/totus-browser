# Eruda

`eruda.min.js` in this folder is [Eruda](https://github.com/liriliri/eruda) 3.4.3, an in-page developer
console, as published on npm (`eruda.js`, integrity
`sha512-J2TsF4dXSspOXev5bJ6mljv0dRrxj21wklrDzbvPmYaEmVoC+2psylyRi70nUPFh1mTQfIBsSusUtAMZtUN+/w==`).
`scripts/totus/update_eruda.py` downloads it and makes two changes, both marked by a comment at the top of
the file:

- the plugin loader of the "Load … Plugin" snippets is disabled and its CDN address replaced by an invalid
  one, because Totus never loads scripts from a remote address;
- licia's `Class` no longer tries `new Function` to name constructors, so that sites whose Content Security
  Policy forbids eval do not receive violation reports.

## Licence

Eruda and every package bundled in it are under the MIT licence. Copyright notices:

| Package | Copyright |
| --- | --- |
| eruda | Copyright (c) 2016-present liriliri |
| licia | Copyright (c) 2016-present liriliri |
| chobitsu | Copyright (c) 2020-present liriliri |
| luna-box-model, luna-console, luna-data-grid, luna-dom-highlighter, luna-dom-viewer, luna-modal, luna-notification, luna-object-viewer, luna-setting, luna-tab, luna-text-viewer | Copyright (c) 2020-present liriliri |
| @babel/runtime (helpers) | Copyright (c) 2014-present Sebastian McKenzie and other contributors |
| css-loader (runtime) | Copyright JS Foundation and other contributors |
| path2d-polyfill | Copyright (c) 2018 Anders Nilsson |

The MIT License (MIT)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
