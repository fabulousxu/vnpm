namespace Vnpm.CLI

def paint (color : Bool) (start finish text : String) : String :=
  if !color || text.isEmpty then text
  else
    let lead := "\x1b[" ++ start ++ "m"
    let stop := "\x1b[" ++ finish ++ "m"
    lead ++ ((text.replace stop (stop ++ lead)).replace "\n" (stop ++ "\n" ++ lead)) ++ stop

structure Branch where
  label : String
  children : List Branch := []
  deriving Inhabited

/-- Archy's multiline labels preserve the vertical guide below a parent. -/
def Branch.render (b : Branch) (unicode : Bool) (pad := "") : String :=
  let vert := if unicode then "│" else "|"
  let mid := if unicode then "├" else "+"
  let last := if unicode then "└" else "`"
  let line := if unicode then "─" else "-"
  let down := if unicode then "┬" else "-"
  let separator := "\n" ++ pad ++ (if b.children.isEmpty then " " else vert) ++ " "
  let head := String.intercalate separator (b.label.splitOn "\n") ++ "\n"
  let parts := b.children.attach.mapIdx fun i member =>
    let child := member.val
    let endRow := i + 1 == b.children.length
    let lead := pad ++ (if endRow then last else mid) ++ line ++
      (if child.children.isEmpty then line else down) ++ " "
    let indent := pad ++ (if endRow then " " else vert) ++ " "
    lead ++ child.render unicode indent
  head ++ String.join parts
termination_by sizeOf b
decreasing_by
  have h := List.sizeOf_lt_of_mem member.property
  cases b
  simp_all only [Branch.mk.sizeOf_spec]
  omega

end Vnpm.CLI
