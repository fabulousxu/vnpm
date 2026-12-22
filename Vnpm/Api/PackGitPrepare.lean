import Vnpm.Api.PackGit
import Vnpm.Lifecycle.GitPrepare

namespace Vnpm.Api.PackGitPrepare

open Lifecycle GitPrepare

def flag (value : Bool) : Json → Bool
  | .bool b => b == value
  | _ => false

/-- The grant comes exclusively from the caller. Treat omitted policy
    frames as passive, including older clients of the binary interface. -/
def access (home : String) (opts : Json) : Prepare.Policy :=
  {ctx := ⟨"/",home⟩, entries := (opts.get "allow").fields,
    ignore := !flag false (opts.get "ignore"), bypass := flag true (opts.get "all")}

def seen (opts : Json) : List String :=
  history [("_PACOTE_NO_PREPARE_",opts.text "history")]

def config (cache : String) (opts : Json) : Config.Layers :=
  ({} : Config.Layers).set .cli {bindings := [
    ("cache",.text (Config.Path.parent cache)),("before",.text (opts.text "before")),
    ("prefer-offline",.flag (flag true (opts.get "preferOffline"))),
    ("prefer-online",.flag (flag true (opts.get "preferOnline"))),
    ("offline",.flag (flag true (opts.get "offline")))]}

inductive Stage where
  | passive
  | directory
  | install (trail : List String)
  deriving Repr, BEq

def cycle : Api.Error := {code := "EGIT",message := "Git preparation recursion limit exceeded"}
def custom : Api.Error :=
  {code := "ENOTSUP",message := "Git preparation requires the built-in vnpm installer"}

def resolve (action : GitPrepare.Action) (external : Bool) : Except Api.Error Stage :=
  match action with
  | .skip => .ok .passive
  | .overflow => .error cycle
  | .directory => .ok .directory
  | .install trail => if external then .error custom else .ok (.install trail)

def schedule (home resolved : String) (opts pkg : Json) : Except Api.Error Stage :=
  resolve (GitPrepare.plan (access home opts) resolved pkg (seen opts)) (!flag false (opts.get "custom"))

/-- Only the expected direct child of the cache's temporary directory
    can receive a materialized snapshot. The random suffix comes from
    mkdtemp in the caller, never from a Git object or archive member. -/
def workspace (cache path : String) : Bool :=
  let base := cache ++ "/tmp/git-clone"
  let tail := (path.drop base.length).toString
  path.startsWith base && tail.length == 6 &&
    tail.toList.all (fun c => c.isAlphanum && c.toNat < 128)

def operation (cache resolved : String) (opts : Json) (trail : Option (List String)) : Wire.Packet :=
  {metadata := .obj [("resolved",.str resolved),
    ("history",(trail.map (fun xs => .str (String.intercalate "\n" xs))).getD .null),
    ("args",if trail.isSome then .arr ((options (config cache opts)).map Json.str) else .null)]}

end Vnpm.Api.PackGitPrepare
