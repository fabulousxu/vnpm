import Vnpm.Archive.Contents
import Vnpm.CLI.ScriptLog
import Vnpm.Data.Display

namespace Vnpm.CLI.TarLog

open Vnpm.Archive.Contents

def log (cfg : Config.Layers) (r : Report) : String := Id.run do
  if cfg.flag "json" then return ""
  let heading := fun title => ScriptLog.line cfg "notice" title ""
  let notice := fun text => ScriptLog.line cfg "notice" "" text
  let label := if cfg.flag "unicode" then "📦  " else "package: "
  let mut text := notice "" ++ notice (label ++ r.name ++ "@" ++ r.version) ++ heading "Tarball Contents"
  if !r.files.isEmpty then
    let lines := r.files.filterMap fun f =>
      if f.path.startsWith "node_modules/" then none else some (Display.bytes f.size false ++ " " ++ f.path)
    text := text ++ notice (String.intercalate "\n" lines)
  if !r.bundled.isEmpty then
    text := text ++ heading "Bundled Dependencies" ++ String.join (r.bundled.map notice)
  text := text ++ heading "Tarball Details" ++ notice ("name: " ++ r.name) ++
    notice ("version: " ++ r.version)
  if !r.filename.isEmpty then text := text ++ notice ("filename: " ++ r.filename)
  text := text ++ notice ("package size: " ++ Display.bytes r.size) ++
    notice ("unpacked size: " ++ Display.bytes r.unpackedSize) ++ notice ("shasum: " ++ r.shasum) ++
    notice ("integrity: " ++ (r.integrity.take 20).toString ++ "[...]" ++ (r.integrity.drop 80).toString)
  if !r.bundled.isEmpty then
    text := text ++ notice s!"bundled deps: {r.bundled.length}" ++
      notice s!"bundled files: {r.entryCount - r.files.length}" ++ notice s!"own files: {r.files.length}"
  return text ++ notice s!"total files: {r.entryCount}" ++ notice ""

def output (cfg : Config.Layers) (reports : List Report) : Result :=
  if cfg.flag "json" then
    .output ((Json.object (reports.map fun r => (r.name,r.json))).render "  ")
  else
    {stdout := String.join (reports.map fun r =>
       replaceFirst (r.filename.dropPrefix "@").toString "/" "-" ++ "\n")
     stderr := String.join (reports.map (log cfg))}

end Vnpm.CLI.TarLog
