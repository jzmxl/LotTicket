# Lot Ticket

Prints a numbered ticket on an X6h thermal printer for every sale in a Whatnot show. Runs on a second iPhone or iPad beside the phone you sell from. Not affiliated with Whatnot.

- `app/` is version 3. `docs/v3-design.md` says what it does and why.
- Every push to `app/` runs the tests and builds `LotTicket.ipa` (unsigned) under **Actions**. Sign it with the same identity and bundle ID as before (`com.jzmx.lotticket`) to keep your token and lot number.
- The Whatnot token is stored only in the device's Keychain. Never put it in this repository.
- The two zip files are the source of versions 1 and 2.

Run the tests with `bash app/Tests/run.sh`.
