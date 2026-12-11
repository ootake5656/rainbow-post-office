class AddAvailableAtToReplies < ActiveRecord::Migration[7.2]
  # Confirmed historical production test data; UTC, from Render deployment records.
  HISTORICAL_REPLY_IDS = [ 11, 12, 14, 15, 16, 17, 18, 19 ].freeze
  HISTORICAL_READ_START = "2026-08-16 14:15:13"
  HISTORICAL_READ_END = "2026-08-17 07:39:01"

  def up
    wait_seconds = case Rails.env.to_s
    when "production" then 300
    when "development", "test" then 60
    else
      raise ActiveRecord::MigrationError, "Confirm the backfill wait time for this environment first"
    end

    # PostgreSQL keeps the lock and all schema/data changes in this migration's transaction.
    execute "SET LOCAL lock_timeout = '5s'"
    execute "LOCK TABLE letters, replies IN SHARE ROW EXCLUSIVE MODE"

    historical_condition = "FALSE"
    if Rails.env.production?
      historical_condition = <<~SQL.squish
        replies.id IN (#{HISTORICAL_REPLY_IDS.join(", ")})
        AND replies.read_at >= TIMESTAMP '#{HISTORICAL_READ_START}'
        AND replies.read_at < TIMESTAMP '#{HISTORICAL_READ_END}'
        AND replies.read_at >= letters.sent_at + INTERVAL '60 seconds'
        AND replies.read_at < letters.sent_at + INTERVAL '300 seconds'
      SQL
      confirmed_count = select_value(<<~SQL).to_i
        SELECT COUNT(*) FROM replies JOIN letters ON letters.id = replies.letter_id
        WHERE #{historical_condition}
      SQL
      unless confirmed_count == HISTORICAL_REPLY_IDS.size
        raise ActiveRecord::MigrationError, "Historical replies do not match all eight confirmed IDs, dates and elapsed times"
      end
    end

    invalid_count = select_value(<<~SQL).to_i
      SELECT COUNT(*) FROM replies
      LEFT JOIN letters ON letters.id = replies.letter_id
      WHERE letters.id IS NULL OR letters.sent_at IS NULL OR letters.status IS DISTINCT FROM 'sent'
         OR (replies.read_at < letters.sent_at + INTERVAL '#{wait_seconds} seconds'
             AND NOT (#{historical_condition}))
    SQL
    if invalid_count.positive?
      raise ActiveRecord::MigrationError,
        "#{invalid_count} replies have missing/inconsistent sent_at, status or read_at; investigate without changing data"
    end

    add_column :replies, :available_at, :datetime
    execute <<~SQL
      UPDATE replies
      SET available_at = CASE WHEN #{historical_condition}
                             THEN replies.read_at
                             ELSE letters.sent_at + INTERVAL '#{wait_seconds} seconds' END
      FROM letters WHERE letters.id = replies.letter_id
    SQL
    change_column_null :replies, :available_at, false
  end

  def down
    remove_column :replies, :available_at
  end
end
