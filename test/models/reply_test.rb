require "test_helper"

class ReplyTest < ActiveSupport::TestCase
  test "requires available_at" do
    reply = build(:reply, available_at: nil)

    assert_not reply.valid?
    assert reply.errors.of_kind?(:available_at, :blank)
  end

  test "database rejects missing available_at when validations are skipped" do
    reply = build(:reply, available_at: nil)

    assert_raises ActiveRecord::NotNullViolation do
      Reply.transaction(requires_new: true) { reply.save!(validate: false) }
    end
  end
end
