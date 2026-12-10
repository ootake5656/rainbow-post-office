require "test_helper"

class LetterTest < ActiveSupport::TestCase
  test "belongs to a pet" do
    association = Letter.reflect_on_association(:pet)

    assert_equal :belongs_to, association.macro
  end

  test "reply becomes available after the configured wait time" do
    wait_time = Rails.application.config.x.reply_wait_time
    letter = create(:letter, status: "sent", sent_at: Time.current - wait_time - 1.second)
    create(:reply, letter: letter)

    assert letter.reply_available?

    letter.update!(sent_at: Time.current)

    assert_not letter.reply_available?
  end
end
