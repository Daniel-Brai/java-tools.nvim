max_line_length = 120
max_code_line_length = 120
max_string_line_length = 120
max_comment_line_length = 120
ignore = {
  "122", -- read-only field of global variable
}
read_globals = {
  "vim",
  "describe",
  "it",
  "assert",
  "before_each",
  "after_each",
  "setup",
  "teardown",
  "pending",
  "stub",
  "spy",
  "mock",
}
globals = {
  
}
-- Empty branches that only hold a comment document cases we skip on purpose.
ignore[#ignore + 1] = "542"
-- `not (a == b)` reads better than `a ~= b` in a few long conditions.
ignore[#ignore + 1] = "581"
