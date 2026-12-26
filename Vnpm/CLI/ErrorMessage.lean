import Vnpm.Config.Redact
import Vnpm.Data.Inspect
import Vnpm.Data.Object
import Vnpm.Package.Name

namespace Vnpm.CLI.ErrorMessage

open Config

/-- A log title and its arguments are separate values. JSON output omits
    the title, joins the arguments, then trims the complete block. -/
structure Row where
  title : String
  args : List Json
  deriving Repr, BEq

def row (title text : String) : Row := ⟨title, [.str text]⟩

/-- Only projected Error arguments carry a message. The message-less
    E401 record remains a plain object when JavaScript joins the row. -/
def argumentText (arg : Json) : String :=
  if let some msg := (arg.get "message").string? then
    if msg.isEmpty then "Error" else "Error: " ++ msg
  else Inspect.asString arg

def Row.text (r : Row) : String :=
  String.intercalate " " (r.args.map argumentText)

structure Message where
  summary : List Row
  detail : List Row := []
  verbose : List String := []
  deriving Repr, BEq

def block (rows : List Row) : String :=
  (String.intercalate "\n" (rows.map Row.text)).trimAscii.toString

def Message.lines (m : Message) : List (String × String) :=
  (m.summary ++ m.detail).map fun r => (r.title, r.text)

/-- Host information is provided by the caller. Absent cache configuration
    must not count as an empty path prefix. A parse error may lack a path
    even when the caller read package.json. -/
structure Context where
  command : String := ""
  cache : Option String := none
  windows : Bool := false
  owner : Option (Nat × Nat) := none
  manifest : Option (String × String) := none
  versions : Json := .obj []

def lock (cmd msg : String) : Message :=
  { summary := [row cmd "This command requires an existing lockfile."],
    detail := [row cmd "Try creating one first with: npm i --package-lock-only",
      row cmd ("Original error: " ++ redact msg)] }

def absentFile (msg file : String) : Message :=
  let hint := if file.isEmpty then "" else "\nCheck if the file '" ++ redact file ++ "' is present."
  { summary := [row "enoent" (redact msg)],
    detail := [row "enoent" ("This is related to npm not being able to find a file.\n" ++ hint)] }

def conflict (path : String) (manifest : Option (String × String)) : Bool :=
  manifest.any fun (root, raw) =>
    !path.isEmpty && path == root && raw.contains "<<<<<<<" && raw.contains "=======" && raw.contains ">>>>>>>"

def malformed (msg path : String) (manifest : Option (String × String)) : Message :=
  if conflict path manifest then
    { summary := [],
      detail := [row "" ("Merge conflict detected in your package.json.\n\n" ++
        "Please resolve the package.json conflict and retry.")] }
  else
    { summary := [row "JSON.parse" (redact msg)],
      detail := [row "JSON.parse" ("Failed to parse JSON data.\n" ++
        "Note: package.json must be actual JSON, not just JavaScript.")] }

def missingRows (id : String) : List Row := Id.run do
  if id.isEmpty || id == "-" then return []
  let initial := s!"The requested resource '{redact id}' could not be found or you do not have permission to access it."
  -- Validate the name itself. The display mask may contain characters
  -- with different package-name semantics, for example '*'.
  let name := (id.take 1).toString ++ ((id.drop 1).takeWhile (· != '@')).toString
  let issues := Package.Name.errors name ++ Package.Name.warnings name
  let extra := if issues.isEmpty then [] else
    ⟨"404", [.str "This package name is not valid, because", .str ""]⟩ ::
      (issues.zipIdx.map fun (msg, i) => row "404" s!" {i+1}. {redact msg}")
  return [row "404" "", ⟨"404", [.str "", .str initial]⟩] ++ extra ++
    [row "404" "", row "404" "Note that you can also install from a",
     row "404" "tarball, folder, http url, or git url."]

def command (cmd : String) (args : List String) : Row :=
  ⟨"command", (.str (redact cmd)) :: args.map (Json.str ∘ redact)⟩

def cacheTarget (ctx : Context) (er : Json) : Bool :=
  ctx.cache.any fun cache =>
    ["path", "dest"].any fun k => (er.get k).string?.any (·.startsWith cache)

/-- A stack is accepted only if the originating layer supplied one.
    Never manufacture a JavaScript stack for a native error. -/
private def permission (ctx : Context) (er : Json) (cached : Bool) : Message := Id.run do
  if let some (uid, gid) := ctx.owner then
    if let some cache := ctx.cache then
      if !ctx.windows && cached then
        return {
          summary := [row "" (String.intercalate "\n" [
            "", "Your cache folder contains root-owned files, due to a bug in previous versions of npm " ++
              "which has since been addressed.",
            "", "To permanently fix this problem, please run:",
            s!"  sudo chown -R {uid}:{gid} \"{redact cache}\""])],
          verbose := ((er.get "stack").string?.map redact).toList }
  let hint := if !ctx.windows then
      "It is likely you do not have the permissions to access this file as the current user"
    else "It's possible that the file was already in use (by a text editor or antivirus), " ++
      "or that you lack permissions to access it."
  return {
    summary := [⟨"", [er]⟩],
    detail := [row "" (String.intercalate "\n" [
      "", "The operation was rejected by your operating system.", hint, "",
      "If you believe this might be a permissions issue, please double-check the permissions of the file " ++
        "and its containing directories, or try running the command again as root/Administrator."])] }

private def child (er : Json) (summary : Json) : Message := Id.run do
  let mut detail := []
  if let some cause := (er.get "cause").get? "message" then
    detail := detail ++ [row "cause" (redact (Inspect.asString cause))]
  if !(er.text "signal").isEmpty then detail := detail ++ [row "signal" (redact (er.text "signal"))]
  if !(er.text "cmd").isEmpty then
    if let .arr args := er.get "args" then
      detail := detail ++ [command (er.text "cmd") (args.map Inspect.asString)]
  for key in ["stdout", "stderr"] do
    if !(er.text key).isEmpty then detail := detail ++ [row "" (redact (er.text key).trimAscii.toString)]
  return { summary := [⟨"", [summary]⟩], detail }

def engine (msg id required : String) (versions : Json) : Message :=
  let reason := "Not compatible with your version of node/npm: " ++ redact id
  let detail := reason ++ "\nRequired: " ++ redact required ++ "\nActual:   " ++ redact versions.render
  { summary := [row "engine" (redact msg), row "engine" reason], detail := [row "notsup" detail] }

def displayFields (er : Json) : Json := Id.run do
  if let .str s := er then return .str (redact s)
  let mut safe := Json.obj []
  for key in ["code", "message", "stack", "file", "path", "dest", "errno", "syscall", "pkgid"] do
    if let some value := er.get? key then
      if let .str text := value then safe := safe.set key (.str (redact text))
      else if let .num n := value then safe := safe.set key (.num n)
  return safe

/-- Shared diagnostic rows for package, process, permission and registry
    errors. OTP challenges, platform checks and peer reports use their
    own typed inputs. No host reads, child processes or log writes. -/
def format (ctx : Context) (er : Json) : Message := Id.run do
  let safe := displayFields er
  let msg := safe.text "message"
  let summary := if msg.isEmpty then safe else Json.str msg
  let one := fun label detail => { summary := [row label msg], detail := [row label detail] : Message }
  let proxy := "If you are behind a proxy, please make sure that the 'proxy' config is set properly.  " ++
    "See: 'npm help config'"
  match er.text "code" with
  | "ENOAUDIT" => return { summary := [row "audit" msg] }
  | "ENOLOCK" => return lock ctx.command msg
  | "ENOENT" => return absentFile msg (safe.text "file")
  | "ENOGIT" => return one "" "\nFailed using git.\nPlease check if you have git installed and in your PATH."
  | "EACCES" | "EPERM" => return permission ctx safe (cacheTarget ctx er)
  | "EJSONPARSE" => return malformed msg (er.text "path") ctx.manifest
  | "ECONNREFUSED" => return { summary := [⟨"", [safe]⟩], detail := [row "" ("\n" ++ proxy)] }
  | "ECONNRESET" | "ENOTFOUND" | "ETIMEDOUT" | "ERR_SOCKET_TIMEOUT" | "EAI_FAIL" =>
    return one "network" ("This is a problem related to network connectivity.\n" ++
      "In most cases you are behind a proxy or have bad network settings.\n\n" ++ proxy)
  | "EMISSINGARG" | "EUNKNOWNTYPE" | "EINVALIDTYPE" | "ETOOMANYARGS" =>
    return {
      summary := [row "typeerror" (safe.text "stack")],
      detail := [row "typeerror" ("This is an error with npm itself. Please report this error at:\n" ++
        "https://github.com/npm/cli/issues")] }
  | "EEXIST" =>
    let dest := if (safe.text "dest").isEmpty then safe.text "path" else safe.text "dest"
    return {
      summary := [row "" msg, row "" ("File exists: " ++ dest)],
      detail := [row "" "Remove the existing file and try again, or run npm",
        row "" "with --force to overwrite files recklessly."] }
  | "EISGIT" =>
    return {
      summary := [row "git" msg, row "git" ("  " ++ safe.text "path")],
      detail := [row "git" "Refusing to remove it. Update manually, or move it out of the way first."] }
  | "EPUBLISHCONFLICT" =>
    return {
      summary := [row "publish fail" "Cannot publish over existing version."],
      detail := ["Update the 'version' field in package.json and try again.", "",
        "To automatically increment version numbers, see:", "  npm help version"].map (row "publish fail") }
  | "ENEEDAUTH" => return one "need auth" "You need to authorize this machine using `npm login`"
  | "ETARGET" =>
    return one "notarget"
      "In most cases you or one of your dependencies are requesting a package version that doesn't exist."
  | "E403" => return one "403" ("In most cases, you or one of your dependencies are requesting a " ++
      "package version that is forbidden by your security policy, or on a server you do not have access to.")
  | "E404" =>
    let text := if msg.startsWith "404" && (msg.toList[3]?).any Char.isWhitespace then
        (msg.drop 3).trimAsciiStart.toString else msg
    return { summary := [row "404" text], detail := missingRows (er.text "pkgid") }
  | "EBADENGINE" =>
    let required := ((er.get? "required").map (·.render)).getD "undefined"
    return engine msg (safe.text "pkgid" "undefined") required ctx.versions
  | "ENOSPC" =>
    return one "nospc"
      "There appears to be insufficient space on your system to finish.\nClear up some disk space and try again."
  | "EROFS" =>
    return one "rofs"
      "Often virtualized file systems, or other file systems that don't support symlinks, give this error."
  | _ => return child er summary

theorem command_argument (cmd arg : String) (args : List String) (i : Nat)
    (input : args[i]? = some arg) :
    (command cmd args).args[i + 1]? = some (.str (redact arg)) := by
  simp [command, List.getElem?_map, input]

theorem other_manifest (path project text : String) (other : path ≠ project) :
    conflict path (some (project, text)) = false := by
  simp [conflict, other]

theorem parse_without_path (msg : String) (manifest : Option (String × String)) :
    (malformed msg "" manifest).summary = [row "JSON.parse" (redact msg)] := by
  cases manifest <;> simp [malformed, conflict]

theorem absent_cache (ctx : Context) (er : Json) (unloaded : ctx.cache = none) :
    cacheTarget ctx er = false := by
  simp [cacheTarget, unloaded]

end Vnpm.CLI.ErrorMessage
