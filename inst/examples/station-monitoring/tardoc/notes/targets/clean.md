# Why `clean` drops readings instead of fixing them

## The decision

When a probe is being serviced it can report values far outside what the
hardware can physically measure. We **drop** those readings rather than
imputing a replacement, so every downstream count stays an honest count of what
was observed.

## What the filter keeps

A reading survives if it lies inside the probe's rated range of -40 to 85
degrees Celsius. Names are standardised to snake_case at the same time, so the
later steps never have to guess at spelling.

## When to revisit

If a station loses more than a few percent of its readings in a week, the cause
is usually a failing probe rather than the weather. That is what `drift_model`
and `drift_flags` are for: they flag it before the report is written.
