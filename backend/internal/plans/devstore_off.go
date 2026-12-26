//go:build !devlogin

package plans

// testPurchase accepts nothing: only Apple's own signature counts.
func testPurchase(string) (transaction, bool) { return transaction{}, false }
