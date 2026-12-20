import Vnpm.Data.QrMatrix

namespace Vnpm.CLI.Qr

def white := "\x1b[47m  \x1b[0m"
def black := "\x1b[40m  \x1b[0m"

def rows (symbol : Vnpm.Qr.Symbol) : List String :=
  let n := symbol.side
  let edge := String.join (List.replicate (n+2) white)
  let body := (List.range n).map fun i =>
    let cells := (List.range n).map fun j => if symbol.grid[i*n+j]! == 1 then black else white
    String.join (white :: cells ++ [white])
  edge :: body ++ [edge]

def render (symbol : Vnpm.Qr.Symbol) := String.intercalate "\n" (rows symbol)

end Vnpm.CLI.Qr
