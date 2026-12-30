import Vnpm.Exec.Command
import Vnpm.Data.NameOrder
import Vnpm.Config.Layers
import Vnpm.SemVer.Version

namespace Vnpm.Exec

open Config Graph

def installed (tree : Tree) (spec : Package.Spec.Result) (cache shallow : Bool)
    (pkg : Option Json := none) : Option Node :=
  if selectByName spec cache then tree.all.find? (matchesRequest spec cache shallow)
  else pkg.bind fun p => tree.all.find? (matchesManifest spec cache p)

structure Need where
  spec : Package.Spec.Result
  pkg : Json

def Need.source (n : Need) : String :=
  n.pkg.text (if n.spec.registry then "_id" else "_from")

structure InstallRequest where
  packages : List String
  missing : List Need
  args : List String
  swap : Bool
  self : Bool
  yes : Option Bool

structure Plan where
  add : List String
  args : List String
  deriving Repr, BEq

def lookup (tree : Tree) (n : Need) := installed tree n.spec true false (some n.pkg)

def additions (tree : Tree) (missing : List Need) : List String :=
  missing.filterMap fun n => if (lookup tree n).isSome then none else some n.source

/-- On a cache hit, do not use a newly advertised executable from a
    registry response in place of the bin in the installed manifest. -/
def cacheArgs (args : List String) (swap : Bool) (hit : Option Node) :=
  if swap then
    match hit with
    | none => Except.ok args
    | some n => substitute args n.pkg
  else .ok args

def plan (tree : Tree) (request : InstallRequest) : Except Package.Spec.Error Plan := do
  let args ← cacheArgs request.args request.swap (request.missing.head?.bind (lookup tree))
  return ⟨additions tree request.missing, args⟩

def cacheText (ordered : List String) : String :=
  String.intercalate "\n" ordered

def cacheKey (packages : List String) : String :=
  cacheText (Collate.sortBy packages id)

/-- Cache identity compares complete canonical package arguments in
    English. The saved _npx.packages list retains the caller's order. -/
def needsRanks (packages : List String) : Bool :=
  decide (2 ≤ packages.length) && !NameOrder.printable packages

def rankedKey (packages : List String) (ranks : Option NameOrder.Table) : Option String :=
  if needsRanks packages then cacheText <$> NameOrder.sortBy? ranks packages id
  else some (cacheKey packages)

def cacheRecord (packages : List String) (pkg : Json) :=
  pkg.set "_npx" (.obj [("packages", .arr (packages.map Json.str))])

inductive Consent
  | proceed | cancel | warn | ask
  deriving Repr, DecidableEq

def consent (add : List String) (yes : Option Bool) (tty ci : Bool) : Consent :=
  if add.isEmpty then .proceed
  else match yes with
    | some true => .proceed
    | some false => .cancel
    | none => if !tty || ci then .warn else .ask

def names (xs : List String) := xs.map fun s => (s.dropSuffix "@").toString

def cancellation (xs : List String) :=
  "npx canceled due to missing packages and no YES option: " ++
    (Json.arr ((names xs).map Json.str)).render

def notice (xs : List String) :=
  let noun := if xs.length == 1 then "package was" else "packages were"
  "The following " ++ noun ++ " not found and will be installed: " ++ String.intercalate ", " (names xs)

def prompt (xs : List String) :=
  "Need to install the following packages:\n" ++ String.intercalate "\n" (names xs) ++ "\nOk to proceed? "

def accepted (text : String) := (SemVer.trim text).toLower.startsWith "y"

def accepts (line : String) :=
  let response := ((line.dropSuffix "\n").dropSuffix "\r").toString
  !line.isEmpty && (response.isEmpty || accepted response)

def setOptions (cfg : Layers) (bindings : Bindings) :=
  let cli := cfg.atSource .cli
  cfg.set .cli {cli with bindings := bindings ++ cli.bindings}

def ownOptions (cfg : Layers) :=
  setOptions cfg [("allow-directory",.text "all"), ("install-links",.flag false)]

def cacheOptions (cfg : Layers) (self : Bool) :=
  let base := if self then ownOptions cfg else cfg
  setOptions base [("dry-run",.flag false), ("package-lock-only",.flag false),
    ("global",.flag false), ("location",.text "project"), ("save",.flag true)]

end Vnpm.Exec
