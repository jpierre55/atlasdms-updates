# AtlasDMS updates

`feed.json` lists the signed AtlasDMS versions. Every AtlasDMS installation reads it once a day.
Each entry is signed offline with the publisher's key; an installation ignores any entry whose
signature does not verify. Do not edit entries by hand: use `license-signer release --feed feed.json`
(see `docs/operations/RELEASING.md` in the AtlasDMS repository).
