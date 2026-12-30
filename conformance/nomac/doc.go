// Package nomac ends a test binary on a Mac, where the fork does not run Go tests. Every Go package with tests
// imports it from a nomac_test.go, which scripts/test_fork_checks.py requires.
package nomac
