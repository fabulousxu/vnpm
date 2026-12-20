import Vnpm.Archive.Contents
import Vnpm.CLI.ScriptLog
import Vnpm.Data.Display

namespace Vnpm.CLI.TarLog

open Vnpm.Archive.Contents

abbrev Notice := String × Option String

/-- npm deduplicates the arguments of a whole notice, before any
    multiline formatting. A heading without arguments is distinct from
    an empty message with the same heading. -/
def events (cfg : Config.Layers) (r : Report) : List Notice := Id.run do
  if cfg.flag "json" then return []
  let heading := fun title => (title,none)
  let notice := fun text => ("",some text)
  let label := if cfg.flag "unicode" then "📦  " else "package: "
  let mut out := [heading "", notice (label ++ r.name ++ "@" ++ r.version), heading "Tarball Contents"]
  if !r.files.isEmpty then
    let lines := r.files.filterMap fun f =>
      if f.path.startsWith "node_modules/" then none else some (Display.bytes f.size false ++ " " ++ f.path)
    out := out ++ [notice (String.intercalate "\n" lines)]
  if !r.bundled.isEmpty then
    out := out ++ [heading "Bundled Dependencies"] ++ r.bundled.map notice
  out := out ++ [heading "Tarball Details", notice ("name: " ++ r.name), notice ("version: " ++ r.version)]
  if !r.filename.isEmpty then out := out ++ [notice ("filename: " ++ r.filename)]
  out := out ++ [notice ("package size: " ++ Display.bytes r.size),
    notice ("unpacked size: " ++ Display.bytes r.unpackedSize), notice ("shasum: " ++ r.shasum),
    notice ("integrity: " ++ (r.integrity.take 20).toString ++ "[...]" ++ (r.integrity.drop 80).toString)]
  if !r.bundled.isEmpty then
    out := out ++ [notice s!"bundled deps: {r.bundled.length}",
      notice s!"bundled files: {r.entryCount - r.files.length}", notice s!"own files: {r.files.length}"]
  return out ++ [notice s!"total files: {r.entryCount}", notice ""]

def render (cfg : Config.Layers) (notices : List Notice) : String :=
  let verbose := ["verbose","silly"].contains (cfg.string "loglevel")
  let lines := if verbose then notices else notices.eraseDups
  String.join (lines.map fun (title,text) => ScriptLog.line cfg "notice" title (text.getD ""))

def output (cfg : Config.Layers) (reports : List Report) : Result :=
  if cfg.flag "json" then
    .output ((Json.object (reports.map fun r => (r.name,r.json))).render "  ")
  else
    {stdout := String.join (reports.map fun r =>
       replaceFirst (r.filename.dropPrefix "@").toString "/" "-" ++ "\n")
     stderr := render cfg (reports.flatMap (events cfg))}

end Vnpm.CLI.TarLog
