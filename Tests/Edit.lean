import Vnpm.Config.Export
import Vnpm.Commands.Config

namespace Tests.Edit

open Vnpm Vnpm.Config

/-- parse-field, nopt.clean and config.get read a file in that order. -/
private def fileDates : IO Unit := do
  let invalid ← Runtime.fileDates [("before",.text "bad")]
  unless invalid.bindings.lookup "before" == some (.invalidDate none) &&
      invalid.asJson "before" .user == .null &&
      (Value.invalidDate none).render == "Invalid Date" do
    throw (IO.userError "Invalid Date must survive until validation")
  let array := Value.array [.str "1970-01-01", .str "  bad  ", .null]
  let input ← Runtime.fileDates [("before",array), ("tag",.text "sample")]
  let iso := "1970-01-01T00:00:00.000Z"
  let prepared := Validation.dateView input
  unless input.bindings.lookup "before" == some array &&
      prepared.bindings == [("before",.null), ("before",.text "bad"), ("before",.text iso),
        ("tag",.text "sample")] &&
      prepared.dateItems.isNone &&
      (Validation.dateView (ConfigCommand.editBinding input "before" (some (.text "new")))).bindings.lookup
        "before" == some (.text "new") do
    throw (IO.userError "date slot order, raw spelling or replacement")
  unless (ConfigCommand.dateSlots false array).isNone &&
      ConfigCommand.dateSlots true (.array [.str iso,.null,.str iso]) == some [some 0,none,some 0] &&
      Runtime.localDateText [some 0,none,some 0] [.str "a",.null,.str "b"] == some "a,,b" &&
      (Runtime.localDateText [some 1] [.null]).isNone &&
      (Runtime.localDateText [] [.str "extra"]).isNone &&
      (Runtime.localDateText [none] []).isNone do
    throw (IO.userError "local date reply validation")

private def repeatedValidation : IO Unit := do
  -- A failed scalar list edit is read again after a later assignment.
  let original : Layer := {bindings := [("color",.flag false),("omit",.text "bad"),
    ("access",.text "bad"),("tag",.text "old")], raw := some "tag=old\n"}
  let validated := {original with bindings := [("color",.flag false),("tag",.text "old")]}
  let restored := Validation.restoreArrays original validated (editing := true)
  let replaced := ConfigCommand.editBinding restored "omit" (some (.text "dev"))
  let deleted := ConfigCommand.editBinding restored "omit" none
  unless restored.bindings == [("color",.flag false),("omit",.undefined),("tag",.text "old")] &&
      restored.raw == original.raw && replaced.bindings.lookup "omit" == some (.text "dev") &&
      deleted.bindings == validated.bindings &&
      (Validation.restoreArrays original validated).bindings == validated.bindings &&
      Validation.validatedGroup "include" (some (.array [.str "bad"])) [] true ==
        [("include",.array [])] &&
      Validation.validatedGroup "access" (some (.array [.str "bad"])) [] true == [] &&
      Validation.validatedGroup "include" none [] true == [] do
    throw (IO.userError "validation after scalar and array edits")

def run : IO Unit := do
  fileDates
  repeatedValidation
  -- test/lib/commands/config.js "config set key1 value1 key2=value2 key3".
  let rawScope := "tag=${TAG}\nscope=${TEAM}\n"
  let user : Layer := {
    raw := some rawScope, path := some "/home/example/.npmrc"
    bindings := [("scope", .text "demo"),("tag", .text "next")] }
  let cfg := ({} : Layers).set .user user
  let current := normalizeScope cfg
  unless current.find "scope" == some (.user,.text "@demo") &&
      (current.atSource .user).raw == some rawScope &&
      Ini.encode (current.atSource .user).document == "tag=${TAG}\nscope=@demo\n" &&
      (normalizeScope current).find "scope" == current.find "scope" do
    throw (IO.userError "winning scope and original snapshot")
  let hidden := normalizeScope (cfg.set .cli {bindings := [("scope",.text "other")]})
  unless hidden.find "scope" == some (.cli,.text "@other") &&
      Ini.encode (hidden.atSource .user).document == rawScope &&
      (hidden.atSource .cli).pendingScope.isNone do
    throw (IO.userError "a command-line scope rewrote a lower source")
  -- definitions.js "global" / "location", config.js "config delete".
  let forced := cfg.set .user {bindings := [("global",.flag true)]}
  let destination := fun bindings => Edit.destination (forced.set .cli {bindings})
  unless (destination [("location",.text "project")]).target == .text "global" &&
      (destination [("global",.flag false),("location",.text "project")]).target == .text "global" &&
      (destination [("location",.text "project"),("global",.flag false)]).target == .text "project" do
    throw (IO.userError "write target lost assignment order")
  let ctx : Context := ⟨"/project","/home/example","/app","/node",[],[]⟩
  let masked := (cfg.set .defaults { bindings := [("color",.flag true)] }).set .user
    { bindings := [("color",field ctx "color" (.text " undefined "))] }
  unless masked.get "color" == some .undefined && masked.render "color" == "undefined" &&
      (masked.publicJson.fields.lookup "color").isNone &&
      field ctx "tag" (.text "undefined") == .text "undefined" &&
      field ctx "color" (.text "null") == .null &&
      Export.encode .undefined == "" do
    throw (IO.userError "undefined visibility and literal string")
  let list := Ini.fileValue ctx "omit" false (.arr [.str "dev",.str "undefined",.null])
  unless list.values == [.text "dev",.undefined,.null] && list.json == .arr [.str "dev",.null,.null] do
    throw (IO.userError "undefined in a list did not keep its index")
  IO.FS.withTempDir fun dir => do
    let path := dir / ".npmrc"
    let raw := "tag=user\n"
    IO.FS.writeFile path raw
    for target in [Value.undefined,.null,.flag false,.text "cli",.text "env",.text "default",
        .text "builtin",.text "not-a-location"] do
      let layer : Layer := {path := some path.toString, raw := some raw, bindings := [("location",target)]}
      let loaded : Runtime.Loaded := {ctx, config := cfg.set .user layer, paths := ⟨"/p","/g"⟩}
      for operation in [Edit.Operation.set [("tag","next")], .delete ["tag"]] do
        let result ← ConfigCommand.mutate loaded operation
        unless result.exitCode == 1 && (← IO.FS.readFile path) == raw do
          throw (IO.userError "invalid destination wrote the fallback file")
  -- lib/commands/config.js keyValues uses the ECMAScript whitespace set.
  for cp in [9,10,11,12,13,32,160,0x1680,0x2000,0x2001,0x2002,0x2003,0x2004,0x2005,
      0x2006,0x2007,0x2008,0x2009,0x200a,0x2028,0x2029,0x202f,0x205f,0x3000,0xfeff] do
    let gap := String.singleton (Char.ofNat cp)
    let key := gap ++ "tag" ++ gap
    let message := "left" ++ gap ++ "right=="
    let value := gap ++ message ++ gap
    let inlineKey := key ++ "=" ++ value
    unless Edit.keyValues [inlineKey] == [("tag", message)] &&
        Edit.keyValues [key, value] == [("tag", message)] &&
        Edit.keyValues ["tag=one", "all=true", inlineKey] == [("tag", message),("all","true")] &&
        Edit.keyValues [key] == [("tag","")] do
      throw (IO.userError s!"config argument whitespace {cp}")
    let initial := Ini.decode "tag=before\nall=true\n"
    let change := Edit.Operation.set (Edit.keyValues ["tag=two", key, gap])
    let .ok onDisk := Edit.edit initial change
      | throw (IO.userError "rejected a whitespace deletion from disk")
    unless initial.entries.lookup "all" == some (.bool true) &&
        onDisk.entries == [("all",.bool true)] && Ini.encode onDisk == "all=true\n" do
      throw (IO.userError "whitespace deletion changed a decoded boolean")
    -- An unsaved assignment still contains the user's raw string.
    let .ok pending := Edit.edit initial (.set [("all","true")])
      | throw (IO.userError "rejected a pending edit")
    let .ok after := Edit.edit pending change
      | throw (IO.userError "rejected a whitespace deletion")
    unless after.entries.lookup "tag" == none && after.entries.lookup "all" == some (.str "true") do
      throw (IO.userError "whitespace deletion changed an unrelated field")
  for cp in [0x180e,0x200b,0x85] do
    let ch := String.singleton (Char.ofNat cp)
    unless Edit.keyValues [ch ++ "tag= " ++ ch ++ " "] == [(ch ++ "tag",ch)] do
      throw (IO.userError s!"trimmed non-whitespace {cp}")
  let changes := Edit.keyValues ["access", "restricted", "all=false", "audit"]
  let raw := "# comment\r\naccess=public\nall=true\naudit=true\nuser-agent=${HOME}\n"
  let doc := Ini.decode raw
  let .ok updated := Edit.edit doc (.set changes) | throw (IO.userError "rejected valid keys")
  unless Ini.encode updated == "access=restricted\nall=false\nuser-agent=${HOME}\n" do
    throw (IO.userError "INI raw field preservation")
  let .error _ := Edit.edit doc (.set [("tag", "t"), ("bogus", "x")]) |
    throw (IO.userError "accepted invalid batch")
  let .ok empty := Edit.edit updated (.delete ["user-agent", "all", "access"]) |
    throw (IO.userError "delete")
  unless (Ini.encode empty).isEmpty && (Edit.keyError? "production").isSome &&
      (Edit.keyError? "//host/:_authToken").isNone && (Edit.keyError? "@team:registry").isNone do
    throw (IO.userError "config mutations")
  -- config.set validates parsed values, but saves the user's spelling.
  for raw in ["0","1","2024-02-29","03/14/2024","2024-11-03T01:30","null","invalid"] do
    let .ok saved := Edit.edit doc (.set [("before",raw),("all",""),("tag","next")])
      | throw (IO.userError "Date config mutation")
    unless saved.entries.lookup "before" == some (.str raw) && saved.entries.lookup "all" == none do
      throw (IO.userError "Date validation rewrote stored text")
  let .text utc ← Runtime.prepareValue "before" (.text "2024-02-29")
    | throw (IO.userError "ISO before value")
  unless utc == "2024-02-29T00:00:00.000Z" &&
      (← Runtime.prepareValue "tag" (.text "1")) == .text "1" &&
      (← Runtime.prepareValue "before" (.text "13")) == .text "13" do
    throw (IO.userError "Date config coercion")
  IO.FS.withTempDir fun dir => do
    let path := dir / ".npmrc"
    let layer : Layer := { path := some path.toString, raw := some raw }
    IO.FS.writeFile path "changed\n"
    let .error _ ← (Runtime.saveConfig layer .user (Ini.encode updated)).toBaseIO |
      throw (IO.userError "overwrote changed config")
    unless (← IO.FS.readFile path) == "changed\n" do throw (IO.userError "lost a concurrent edit")
  IO.println "Config validation, mutation and stale write tests passed."

end Tests.Edit
