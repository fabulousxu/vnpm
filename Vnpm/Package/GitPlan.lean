import Vnpm.Config.Paths

namespace Vnpm.Package.GitPlan

open Config

structure Options where
  enabled : Bool
  force : Bool
  hooks : Bool
  allowSame : Bool
  signCommit : Bool
  signTag : Bool
  message : String
  tagPrefix : String
  deriving BEq, Repr

def options (cfg : Layers) : Options :=
  ⟨cfg.flag "git-tag-version", cfg.flag "force", cfg.flag "commit-hooks",
    cfg.flag "allow-same-version", cfg.flag "sign-git-commit", cfg.flag "sign-git-tag",
    cfg.string "message", cfg.string "tag-version-prefix"⟩

def describe : List String := ["describe", "--tags", "--abbrev=0", "--match=*.*.*"]

def status : List String := ["status", "--porcelain=v1", "-uno"]

def invoke (args : List String) := "--no-replace-objects" :: args

inductive State where
  | outside | missing | clean | dirty
  deriving DecidableEq, Repr

structure Permission where
  publishTag : Bool
  warning : String := ""
  deriving BEq, Repr

def disabled : Permission := ⟨false, ""⟩

def missingMessages : List String :=
  ["This is a Git checkout, but the git command was not found.",
   "npm could not create a Git tag for this release!"]

def check (opts : Options) (state : State) : Except String Permission :=
  if !opts.enabled then .ok disabled
  else match state with
    | .outside => .ok disabled
    | .missing => .ok ⟨false, String.intercalate " " missingMessages⟩
    | .clean => .ok ⟨true, ""⟩
    | .dirty => if opts.force then
        .ok ⟨true, "Git working directory not clean, proceeding forcefully."⟩
      else .error "Git working directory not clean."

inductive Step where
  | addManifest | addLock | commit | tag
  deriving DecidableEq, Repr

def steps (permission : Permission) (lockUpdated : Bool) : List Step :=
  if permission.publishTag then
    [.addManifest] ++ (if lockUpdated then [.addLock] else []) ++ [.commit, .tag]
  else []

def arguments (opts : Options) (path version : String) (step : Step) : List String :=
  let message := opts.message.replace "%s" version
  match step with
  | .addManifest => ["add", Path.absolute path "package.json"]
  | .addLock => ["add", Path.absolute path "package-lock.json"]
  | .commit =>
    ["commit"] ++ (if opts.hooks then [] else ["-n"]) ++
    (if opts.allowSame then ["--allow-empty"] else []) ++
    (if opts.signCommit then ["-S"] else []) ++ ["-m", message]
  | .tag =>
    let flags := "-" ++ (if opts.signTag then "s" else "") ++ (if opts.allowSame then "f" else "") ++ "m"
    ["tag", flags, message, opts.tagPrefix ++ version]

end Vnpm.Package.GitPlan
