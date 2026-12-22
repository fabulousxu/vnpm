import Vnpm.Config.CI

namespace Vnpm.Config.Agent

/-- The library replaces one variable globally, then the next variable
    in that result. Preserve unknown, incomplete and nested placeholders. -/
def piece (name value rest : String) : String :=
  let token := name ++ "}"
  if (rest.take token.length).toString.toLower == token then
    value ++ (rest.drop token.length).toString
  else "{" ++ rest

def replace (text name value : String) : String :=
  let parts := text.splitOn "{"
  parts.headD "" ++ String.join (parts.tail.map (piece name value))

def variables (node npm os arch : String) (workspace : Bool) (ci : String) := [
  ("node-version",node),("npm-version",npm),("platform",os),("arch",arch),
  ("workspaces",toString workspace),("ci",ci)]

def render (template : String) (vars : List (String × String)) : String :=
  JS.trim (vars.foldl (fun s entry => replace s entry.1 entry.2) template)

end Vnpm.Config.Agent
