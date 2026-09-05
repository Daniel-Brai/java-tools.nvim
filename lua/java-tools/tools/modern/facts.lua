---@mod java-tools.tools.modern.facts what each Java release has
---
---@brief [[
---One table of the release that made each language feature or API final, and the
---releases where it was a preview. Every rule asks `supported` with the project's Java
---major, so a suggestion never needs a newer release than the project compiles with.
---
---A preview feature only counts when the build enables preview, because `javac` refuses
---it otherwise. Previews are tied to one JDK: `--enable-preview` needs `--release` to
---equal the JDK's own version, which is why a preview window ends where the feature
---became final.
---
---  Switch expressions: preview in 12 and 13 (JEP 325, 354), final in 14 (JEP 361).
---  Text blocks: preview in 13 and 14 (JEP 355, 368), final in 15 (JEP 378).
---  Records and pattern matching for instanceof: preview in 14 and 15, final in 16
---  (JEP 395, JEP 394).
---  Sealed classes: preview in 15 and 16, final in 17 (JEP 409).
---  Pattern matching for switch: preview in 17 to 20, final in 21 (JEP 441).
---  Record patterns: preview in 19 and 20, final in 21 (JEP 440).
---@brief ]]

local M = {}

---@class java-tools.modern.Feature
---@field final integer First release where it is final.
---@field preview? integer First release where it was a preview.

---@type table<string, java-tools.modern.Feature>
M.FEATURES = {
  var = { final = 10 },
  is_blank = { final = 11 },
  optional_is_empty = { final = 11 },
  collection_factories = { final = 9 },
  stream_to_list = { final = 16 },
  switch_expression = { final = 14, preview = 12 },
  text_blocks = { final = 15, preview = 13 },
  records = { final = 16, preview = 14 },
  instanceof_pattern = { final = 16, preview = 14 },
  sealed = { final = 17, preview = 15 },
  switch_patterns = { final = 21, preview = 17 },
  record_patterns = { final = 21, preview = 19 },
}

---Whether `feature` can be written on Java `major`.
---@param feature string
---@param major integer|nil The project's Java, nil when unknown.
---@param preview boolean Whether the build enables preview features.
---@return boolean
function M.supported(feature, major, preview)
  local f = M.FEATURES[feature]

  if not major or not f then
    return false
  end

  return major >= f.final or (preview and f.preview ~= nil and major >= f.preview)
end

return M
