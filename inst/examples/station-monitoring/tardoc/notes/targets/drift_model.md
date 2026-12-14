# How the drift model is used

## What it fits

One straight line per station: temperature against day of the year. The slope is
the seasonal drift. It is a crude check, not a forecast.

## Reading the result

A probe that has started wandering shows a slope well outside the other
stations. Compare a station only against its neighbours, never against a fixed
number, because the cold stations really are colder.
