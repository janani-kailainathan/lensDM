// Package adminlog records what administrators do.
package adminlog

import (
	"context"

	"github.com/jackc/pgx/v5"
)

// Record writes one action in the transaction that performs it, so neither can
// happen without the other. Entries outlive deleted accounts: never put names,
// ID numbers or other personal details in them.
func Record(ctx context.Context, tx pgx.Tx, admin, action, targetType, targetID string, details map[string]any) error {
	if details == nil {
		details = map[string]any{}
	}
	_, err := tx.Exec(ctx, `INSERT INTO admin_actions (admin, action, target_type, target_id, details) VALUES ($1, $2, $3, $4, $5)`,
		admin, action, targetType, targetID, details)
	return err
}
