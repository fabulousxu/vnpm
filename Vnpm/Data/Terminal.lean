namespace Vnpm.Terminal

inductive State where
  | plain | esc | csi | osc | oscEsc
  deriving Repr

/-- Strip common CSI sequences and OSC hyperlinks from registry strings. -/
def strip (text : String) : String := Id.run do
  let mut state := State.plain
  let mut output := ""
  for c in text.toList do
    match state with
    | .plain =>
      if c == '\x1b' then state := .esc
      else if c == '\u009b' then state := .csi
      else output := output.push c
    | .esc =>
      if c == '[' then state := .csi
      else if c == ']' then state := .osc
      else state := .plain
    | .csi =>
      if c >= '@' && c <= '~' then state := .plain
    | .osc =>
      if c == '\x07' then state := .plain
      else if c == '\x1b' then state := .oscEsc
    | .oscEsc => state := if c == '\\' then .plain else .osc
  return output

end Vnpm.Terminal
