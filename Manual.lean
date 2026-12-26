import Vnpm.Documentation.Manual

/-- Build-time renderer. Input and output are JSON objects keyed by relative
    manual paths. The renderer has no access to the filesystem or network. -/
def main : IO UInt32 := do
  let text ← (← IO.getStdin).readToEnd
  match Vnpm.Json.parse text >>= Vnpm.Documentation.renderAll with
  | .ok pages => IO.println pages.render; return 0
  | .error msg => IO.eprintln msg; return 1
