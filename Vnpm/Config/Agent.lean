import Vnpm.Config.CI
import Vnpm.Config.Layers

namespace Vnpm.Config.Agent

/-- The three definition callbacks that recalculate the user agent.
    They read the source's own object and its lower-priority prototypes. -/
def refresh (cfg : Layers) (src : Source) : Bool :=
  ["user-agent","workspace","workspaces"].any (fun key => (cfg.read src key).isSome)

def visibleVersion (cfg : Layers) (order : List Source) : Option (Source × Value) :=
  cfg.selectFrom "npm-version" (order.dropWhile (fun src => !refresh cfg src))

def npmVersion (cfg : Layers) : String :=
  ((visibleVersion cfg priority).map Prod.snd).getD .undefined |>.render

/-- The library replaces one variable globally, then the next variable
    in that result. Preserve unknown, incomplete and nested placeholders. -/
def piece (name value rest : String) : String :=
  let token := name ++ "}"
  if (rest.take token.length).toString.toLower == token then
    value ++ (rest.drop token.length).toString
  else "{" ++ rest

/-- Replacement strings without capture groups, as used by the
user-agent formatter. Offsets always refer to the input to this pass. -/
def expand (text : String) (start : Nat) (matched : String) : String → List Char → String
  | out, [] => out
  | out, '$' :: '$' :: rest => expand text start matched (out.push '$') rest
  | out, '$' :: '&' :: rest => expand text start matched (out ++ matched) rest
  | out, '$' :: '`' :: rest =>
    expand text start matched (out ++ (text.take start).copy) rest
  | out, '$' :: '\'' :: rest =>
    expand text start matched (out ++ (text.drop (start + matched.length)).copy) rest
  | out, c :: rest => expand text start matched (out.push c) rest

def step (text name value : String) (state : Nat × String) (rest : String) : Nat × String :=
  let token := name ++ "}"
  let raw := (rest.take token.length).copy
  let next := state.1 + 1 + rest.length
  if raw.toLower == token then
    let out := expand text state.1 ("{" ++ raw) state.2 value.toList
    (next, out ++ (rest.drop token.length).copy)
  else (next, state.2 ++ "{" ++ rest)

def replace (text name value : String) : String :=
  let parts := text.splitOn "{"
  let first := parts.headD ""
  if value.contains '$' then
    (parts.tail.foldl (step text name value) (first.length, first)).2
  else first ++ String.join (parts.tail.map (piece name value))

def variables (node npm os arch : String) (workspace : Bool) (ci : String) := [
  ("node-version",node),("npm-version",npm),("platform",os),("arch",arch),
  ("workspaces",toString workspace),("ci",ci)]

def render (template : String) (vars : List (String × String)) : String :=
  JS.trim (vars.foldl (fun s entry => replace s entry.1 entry.2) template)

end Vnpm.Config.Agent
