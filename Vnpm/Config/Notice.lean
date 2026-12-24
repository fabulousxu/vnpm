namespace Vnpm.Config.Notice

/-- Queued warnings keep the terminal segment even when it is empty.
    CLI and file validation instead use the original key in that case. -/
def base (key : String) : Option String :=
  if key.contains ':' then (key.splitOn ":").getLast? else none

def message (source key : String) : String × String :=
  let short := base key
  let label := short.getD key
  let suffix := if short.isSome then s!" ({key})" else ""
  let change := if source == "env" then "error in a future major version" else
    "stop working in the next major version"
  (label,s!"Unknown {source} config \"{label}\"{suffix}. This will {change} of npm. " ++
    "See `npm help npmrc` for supported config options.")

end Vnpm.Config.Notice
