package nomac

import (
	"fmt"
	"os"
)

func init() {
	fmt.Fprintln(os.Stderr, "Do not run `go test` on a Mac. Commit, push, then run scripts/hearth-check.sh.")
	os.Exit(1)
}
