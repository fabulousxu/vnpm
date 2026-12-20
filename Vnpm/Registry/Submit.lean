import Vnpm.Registry.Redirect

namespace Vnpm.Registry.Submit

open Config Http Address

inductive Method where
  | put | post | delete | patch
  deriving Repr, DecidableEq

def Method.text : Method → String
  | .put => "PUT"
  | .post => "POST"
  | .delete => "DELETE"
  | .patch => "PATCH"

structure Change where
  method : Method
  data : Option ByteArray := none
  contentType : String := "application/json"

def json (method : Method) (body : Json) : Change :=
  {method, data := some body.render.toUTF8}

def annotate (req : Request) (change : Change) : Request :=
  let extra := if change.data.isSome then [("content-type",change.contentType)]
    else if change.method == .put || change.method == .post then [("content-length","0")] else []
  {req with headers := req.headers ++ extra, cache := false}

def attempts (n : Nat) (change : Option Change) : Nat :=
  if change.any (·.method == .post) then 0 else n

def continueWith (status : Nat) (change : Option Change) : Option Change :=
  if status == 303 || (change.any (·.method == .post) && [301,302].contains status) then none
  else change

def invalidates (status : Nat) (change : Option Change) :=
  change.isSome && 200 ≤ status && status < 400

def under (scope target : URL) : Bool :=
  sameOrigin scope target &&
    (target.path == scope.path || target.path.startsWith ((scope.path.dropSuffix "/").toString ++ "/"))

/-- A mutation cannot be redirected to a new origin, outside the selected
    registry path or across the boundary of a credential. -/
def allowed (scope : URL) (req : Request) (target : URL) (cfg : Layers) : Bool :=
  under scope target && (Address.parse req.url).any fun source =>
    Credentials.forward cfg source target req.headers == req.headers &&
    Credentials.identity cfg source == Credentials.identity cfg target

def next (scope : URL) (cfg : Layers) (req : Request) (res : Response)
    (change : Option Change) (hop : Nat) : Except Failure (Request × Option Change) := do
  let redirected ← Redirect.follow cfg req res hop
  let some target := Address.parse redirected.url | throw ⟨"ERR_INVALID_URL","Invalid URL"⟩
  if !allowed scope req target cfg then
    throw ⟨"EUNSAFEREDIRECT","Refusing registry write redirect outside its credential scope"⟩
  let change := continueWith res.status change
  let fields := if change.isNone then redirected.headers.filter (·.1 != "content-length")
    else redirected.headers
  return ({redirected with headers := fields},change)

abbrev Result := Except Failure (Option Response)

/-- No transport callback on preview, cache-only or out-of-scope paths.
    A preview is represented independently of HTTP success. -/
def dispatch {m : Type → Type} [Monad m] (dry offline : Bool) (base url : String)
    (send : URL → m Outcome) : m Result := do
  if dry then return .ok none
  if offline then return .error (unavailable url)
  let some scope := Address.parse base | return .error ⟨"ERR_INVALID_URL","Invalid registry URL"⟩
  let some target := Address.parse url | return .error ⟨"ERR_INVALID_URL","Invalid URL"⟩
  unless under scope target do return .error ⟨"EUNSAFEURL","Refusing write outside the selected registry"⟩
  return (← send scope).map some

end Vnpm.Registry.Submit
