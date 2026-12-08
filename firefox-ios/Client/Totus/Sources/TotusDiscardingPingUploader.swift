// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Glean

/// Drops every ping on the device instead of sending it.
///
/// Upload is already off and the endpoint never resolves; this uploader makes sure nothing reaches the
/// network even if a ping that ignores the upload switch is submitted.
struct TotusDiscardingPingUploader: PingUploader {
    func upload(request: CapablePingUploadRequest, callback: @escaping @Sendable (UploadResult) -> Void) {
        callback(.incapable(unused: 0))
    }
}
