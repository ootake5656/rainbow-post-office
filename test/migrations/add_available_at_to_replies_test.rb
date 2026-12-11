require "test_helper"
require "minitest/mock"
require_relative "../../db/migrate/20261211010000_add_available_at_to_replies"

class AddAvailableAtToRepliesTest < ActiveSupport::TestCase
  setup do
    @connection = ActiveRecord::Base.connection
    @original_search_path = @connection.schema_search_path
    @schema = "available_at_test_#{SecureRandom.hex(6)}"
    @connection.execute("CREATE SCHEMA #{@schema}")
    @connection.schema_search_path = @schema
    @connection.create_table(:letters) do |table|
      table.text :content
      table.string :status
      table.datetime :sent_at
    end
    @connection.create_table(:replies) do |table|
      table.bigint :letter_id
      table.text :content
      table.datetime :read_at
      table.timestamps
    end
    @sent_at = Time.utc(2026, 12, 1, 12)
    @migration = AddAvailableAtToReplies.new
  end

  teardown do
    @connection.schema_search_path = @original_search_path
    @connection.execute("DROP SCHEMA #{@schema} CASCADE")
    @connection.schema_cache.clear!
    Reply.reset_column_information
    Letter.reset_column_information
  end

  test "production backfills five minutes and preserves all original fields" do
    insert_pair(read_at: @sent_at + 300)
    insert_historical_replies
    before = original_fields

    migrate_up("production")

    assert_equal @sent_at + 300, @connection.select_value("SELECT available_at FROM replies WHERE id = 1")
    assert_equal before, original_fields
    assert_not @connection.columns(:replies).find { |column| column.name == "available_at" }.null
    @migration.suppress_messages { @migration.migrate(:down) }
    assert_not @connection.column_exists?(:replies, :available_at)
    assert_equal before, original_fields
  end

  test "development and test backfill one minute independent of the current setting" do
    insert_pair
    original_wait = Rails.application.config.x.reply_wait_time
    begin
      Rails.application.config.x.reply_wait_time = 2.hours
      %w[development test].each do |environment|
        migrate_up(environment)
        assert_equal @sent_at + 60, @connection.select_value("SELECT available_at FROM replies WHERE id = 1")
        @migration.suppress_messages { @migration.migrate(:down) }
      end
    ensure
      Rails.application.config.x.reply_wait_time = original_wait
    end
  end

  test "stops without changing data when sent_at is missing" do
    insert_pair(sent_at: nil)
    assert_safe_rejection
  end

  test "stops without changing data when read_at is earlier than availability" do
    insert_pair(read_at: @sent_at + 299)
    assert_safe_rejection
  end

  test "stops without changing data when the letter is not sent" do
    insert_pair(status: "draft")
    assert_safe_rejection
  end

  test "stops without changing data when a letter is missing" do
    insert_pair
    @connection.execute("DELETE FROM letters")
    assert_safe_rejection
  end

  test "rolls back the new column and backfill if adding the constraint fails" do
    insert_pair
    insert_historical_replies
    before = original_fields
    failure = ->(*) { raise ActiveRecord::MigrationError, "simulated failure" }

    @connection.stub(:change_column_null, failure) do
      assert_raises(ActiveRecord::MigrationError) { migrate_up("production") }
    end

    assert_not @connection.column_exists?(:replies, :available_at)
    assert_equal before, original_fields
  end

  test "confirmed historical replies use read_at without changing original data" do
    insert_historical_replies
    before = original_fields
    migrate_up("production")
    assert_equal 8, @connection.select_value("SELECT COUNT(*) FROM replies WHERE available_at = read_at").to_i
    assert_equal before, original_fields
  end

  test "historical exceptions require every confirmed ID" do
    insert_historical_replies
    @connection.execute("DELETE FROM replies WHERE id = 19")
    assert_rejection_without_seeding
  end

  test "historical exceptions reject null dates, dates outside the period and invalid elapsed times" do
    insert_historical_replies
    original_read = @connection.select_value("SELECT read_at FROM replies WHERE id = 11")
    [ nil, Time.utc(2026, 8, 16, 14, 15, 12), Time.utc(2026, 8, 17, 7, 39, 1),
      Time.utc(2026, 8, 17, 0, 0, 59), Time.utc(2026, 8, 17, 0, 5) ].each do |read_at|
      @connection.execute("UPDATE replies SET read_at = #{@connection.quote(read_at)} WHERE id = 11")
      assert_rejection_without_seeding
    end
    @connection.execute("UPDATE replies SET read_at = #{@connection.quote(original_read)} WHERE id = 11")
  end

  test "historical exceptions accept exactly sixty seconds but reject unlisted early reads" do
    insert_historical_replies
    @connection.execute("UPDATE replies SET read_at = '2026-08-17 00:01:00' WHERE id = 11")
    insert_pair(read_at: @sent_at + 120)
    assert_rejection_without_seeding
    @connection.execute("UPDATE replies SET read_at = NULL WHERE id = 1")
    migrate_up("production")
    assert_equal Time.utc(2026, 8, 17, 0, 1), @connection.select_value("SELECT available_at FROM replies WHERE id = 11")
  end

  test "historical exceptions do not apply in development or test" do
    insert_historical_replies
    @connection.execute("UPDATE replies SET read_at = '2026-08-17 00:00:59' WHERE id = 11")
    %w[development test].each do |environment|
      assert_raises(ActiveRecord::MigrationError) { migrate_up(environment) }
      assert_not @connection.column_exists?(:replies, :available_at)
    end
  end

  private

  def migrate_up(environment)
    Rails.stub(:env, ActiveSupport::StringInquirer.new(environment)) do
      @connection.transaction(requires_new: true) do
        @migration.suppress_messages { @migration.migrate(:up) }
      end
    end
  end

  def insert_pair(sent_at: @sent_at, read_at: nil, status: "sent")
    quote = @connection.method(:quote)
    @connection.execute(<<~SQL)
      INSERT INTO letters (id, content, status, sent_at)
      VALUES (1, 'original letter', #{quote.call(status)}, #{quote.call(sent_at)})
    SQL
    @connection.execute(<<~SQL)
      INSERT INTO replies (id, letter_id, content, read_at, created_at, updated_at)
      VALUES (1, 1, 'original reply', #{quote.call(read_at)}, #{quote.call(@sent_at)}, #{quote.call(@sent_at)})
    SQL
  end

  def original_fields
    [
      @connection.select_all("SELECT id, content, status, sent_at FROM letters ORDER BY id").to_a,
      @connection.select_all("SELECT id, letter_id, content, read_at, created_at, updated_at FROM replies ORDER BY id").to_a
    ]
  end

  def insert_historical_replies
    AddAvailableAtToReplies::HISTORICAL_REPLY_IDS.each do |id|
      @connection.execute("INSERT INTO letters (id, content, status, sent_at) VALUES (#{id}, 'historical letter', 'sent', '2026-08-17 00:00:00')")
      @connection.execute("INSERT INTO replies (id, letter_id, content, read_at, created_at, updated_at) VALUES (#{id}, #{id}, 'historical reply', '2026-08-17 00:02:00', '2026-08-17 00:00:00', '2026-08-17 00:02:00')")
    end
  end

  def assert_rejection_without_seeding
    before = original_fields
    assert_raises(ActiveRecord::MigrationError) { migrate_up("production") }
    assert_not @connection.column_exists?(:replies, :available_at)
    assert_equal before, original_fields
  end

  def assert_safe_rejection
    insert_historical_replies
    before = original_fields
    assert_raises(ActiveRecord::MigrationError) { migrate_up("production") }
    assert_not @connection.column_exists?(:replies, :available_at)
    assert_equal before, original_fields
  end
end
