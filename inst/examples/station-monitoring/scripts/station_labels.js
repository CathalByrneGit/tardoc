// Labels used by the station map, kept next to the pipeline that feeds it.

/**
 * Format a station id the way the map shows it, e.g. 7 -> "ST-007".
 */
function stationLabel(id) {
  return "ST-" + String(id).padStart(3, "0");
}

/**
 * Colour for a drift flag: red when flagged, grey when not.
 */
function flagColour(flagged) {
  return flagged ? "#d20f39" : "#9ca0b0";
}

module.exports = { stationLabel, flagColour };
