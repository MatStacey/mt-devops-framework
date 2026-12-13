#!/usr/bin/env python3
"""
Turn a date into epoch seconds, for systems without GNU date.

Used by __mt_activity_epoch (20-vcs/56-activity.sh). Reads a subset of what
`date -d` does: ISO dates and times (local unless an offset is given), now,
today, yesterday and "<n> minutes|hours|days|weeks|months|years ago".

Usage:
    parse_date.py <date>

Outputs:
    Epoch seconds.

Returns:
    Exit code 0, or 1 if the date is not understood.
"""

import calendar
import re
import sys
from datetime import datetime, timedelta

AGO = re.compile(r"(\d+) (minute|hour|day|week|month|year)s? ago")
MONTHS_PER_YEAR = 12


def months_before(moment: datetime, months: int) -> datetime:
    """Step back whole months, keeping the day where the month has it."""
    year, month = divmod(
        moment.year * MONTHS_PER_YEAR + moment.month - 1 - months, MONTHS_PER_YEAR
    )
    day = min(moment.day, calendar.monthrange(year, month + 1)[1])
    return moment.replace(year=year, month=month + 1, day=day)


def parse(text: str, now: datetime) -> datetime:
    """Return the moment text names, raising ValueError if it names none."""
    text = text.strip()
    if text.lower() in ("now", "today"):
        return now
    if text.lower() == "yesterday":
        return now - timedelta(days=1)
    ago = AGO.fullmatch(text.lower())
    if ago:
        count, unit = int(ago[1]), ago[2]
        if unit == "month":
            return months_before(now, count)
        if unit == "year":
            return months_before(now, count * MONTHS_PER_YEAR)
        return now - timedelta(**{f"{unit}s": count})
    return datetime.fromisoformat(text)


def main(text: str) -> int:
    """Print the epoch seconds of text."""
    try:
        print(int(parse(text, datetime.now().astimezone()).timestamp()))
    except (ValueError, OverflowError):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
