# Lot Ticket 3 - design (approved 30 December 2026)

**Why:** a real Whatnot auction sale didn't print during a live show. Version 3 must print every sale without babysitting, and make it obvious when something stops.

**Setup:** Lot Ticket runs in front on a second iPhone or iPad. Whatnot runs on the main phone.

## What it does
- Reconnects to the printer by itself and prints everything that queued up meanwhile.
- One interrupted ticket never blocks the rest. A ticket that was only part sent is sent again with the same number (3 tries).
- Every sale is listed as printed, queued, waiting or skipped, with the reason, and can be printed or reprinted.
- A show can start "from now" or include sales already made. If the app closes mid-show it resumes and catches up.
- Tickets: huge lot number, then buyer, item, price, quantity, sale type, show, date and time, order number. Each can be turned off.
- Pre-show check, and a practice show that uses the real queue with made-up sales.
- Three looks, switchable: Control desk, Ticket roll, Big board.

## Approaches considered
- **Keep checking Whatnot from the app (chosen).** No server, no cost; works because the app stays in front.
- Whatnot webhooks: needs an always-on server.
- Patching version 2 in place: its counter allows one pending ticket at a time, which is the cause of the blocking.

## Not included
- Running behind Whatnot on the same phone.
- Automatic out-of-paper detection: the X6h status reply isn't documented.

## Kept from version 2
Printer protocol and pacing, bundle ID, saved token, next number and the list of sales already printed.
