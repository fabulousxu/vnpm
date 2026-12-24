import Vnpm.Config.Edit
import Vnpm.Config.Display

namespace Vnpm.Config.Editor

structure Invocation where
  program : String
  args : List String
  deriving Repr, BEq

/-- The config loader trims the command string. A sequence of ECMAScript
    whitespace separates words. Quotes and backslashes remain literal. -/
def words (text : List Char) : List String :=
  ((text.splitOnP JS.whitespace).filter (!·.isEmpty)).map String.ofList

def invocation (editor path : String) : Option Invocation := do
  let program :: args := words editor.toList | none
  return ⟨program, args ++ [path]⟩

/-- The template uses definition defaults, not the loaded values. Only the
    environment-dependent definitions are recomputed at runtime. -/
def optionLines (ctx : Context) (progress := false) : List String :=
  let dynamic := (defaults ctx).bindings
  defaultEntries.map fun (key, raw) =>
    let value : Value := match key with
      | "progress" => .flag progress
      | "cache" => .text (cacheDefault ctx.env System.Platform.isWindows)
      | "node-gyp" | "viewer" => (dynamic.lookup key).getD raw
      | "editor" | "shell" | "color" | "unicode" | "omit" =>
        (environmentDefault ctx.env System.Platform.isWindows key).getD raw
      | _ => raw
    let value := match value with
      | .emptyList => Json.arr []
      | .text v => if key == "omit" then .arr [.str v] else .str v
      | other => other.json
    let line := Ini.encodeFields [(key, value)]
    "; " ++ line.replace "\n" "\n; "

def rows (contents : String) : List String :=
  (contents.replace "\r\n" "\n").splitOn "\n"

def templateRows (ctx : Context) (location : Edit.Location) (path : String)
    (ordered : List String) (progress : Bool) : String :=
  let sorted := JS.trim (String.intercalate "\n" ordered)
  String.intercalate "\n" [
    ";;;;",
    s!"; npm {location.source.label}config file: {path}",
    "; this is a simple ini-formatted file",
    "; lines that start with semi-colons are comments",
    "; run `npm help 7 config` for documentation of the various options",
    ";",
    "; Configs like `@scope:registry` map a scope to a given registry url.",
    ";",
    "; Configs like `//<hostname>/:_authToken` are auth that is restricted",
    "; to the registry host specified.",
    "", sorted, "", ";;;;",
    "; all available options shown below with default values",
    ";;;;", "", "", String.intercalate "\n" (optionLines ctx progress), ""]

def template (ctx : Context) (location : Edit.Location) (path contents : String) (progress := false) : String :=
  templateRows ctx location path (sortKeys (rows contents)) progress

end Vnpm.Config.Editor
