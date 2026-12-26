import Vnpm.Registry.Stage
import Vnpm.CLI.KeyValues

namespace Tests.Stage

open Vnpm Registry.Stage

-- test/lib/utils/key-values.js "logObject with all values skipped produces no output"
def emptyOutput : IO Unit := do
  for color in [false, true] do
    -- Missing JS properties do not have an entry in Json.Fields.
    for fields in [[], [("a", Json.null)], [("a", Json.null), ("b", Json.null)]] do
      unless CLI.KeyValues.render color fields == "" do
        throw (IO.userError "filtered key-values produced output")
  unless CLI.KeyValues.render false [("a", .str "yes"), ("b", .null), ("c", .str "also")] ==
      "a: yes\nc: also" do throw (IO.userError "default key-values predicate")

def run : IO Unit := do
  emptyOutput
  let id := "1de6f3db-2ed9-4d72-b3dd-8f0e2b474a2f"
  let some (url,change) := Decision.approve.request id false | throw (IO.userError "approve")
  let some (resource,remove) := Decision.reject.request id.toUpper false | throw (IO.userError "reject")
  if url != path id ++ "/approve" || change.method != .post || resource != path id.toUpper ||
      remove.method != .delete || (Decision.approve.request id true).isSome ||
      (Decision.reject.request (id ++ "/other") false).isSome || Uuid.valid (id.replace "1" "z") then
    throw (IO.userError "stage decision")
  let page := Array.replicate 100 Json.null
  if (Registry.Stage.append #[] page (some 101)).2 || !(Registry.Stage.append page page (some 200)).2 ||
      !(Registry.Stage.append page #[] none).2 || listPath 12 (some "@s/p") !=
        "/-/stage?page=12&perPage=100&package=%40s%2Fp" || (items .null).isOk then
    throw (IO.userError "stage pagination")
  let entry := Json.obj [("actor",.str "bot"),("actorType",.str "ci"),("version",.str "1.0.0"),
    ("extra",.bool false),("tag",.null)]
  unless CLI.KeyValues.render false (fields entry) == "version: 1.0.0\nstaged by: bot (ci)\nextra: false" do
    throw (IO.userError "stage fields")
  IO.println "Stage IDs, requests, pagination and record formatting passed."

end Tests.Stage
