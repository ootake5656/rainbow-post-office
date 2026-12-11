require "test_helper"
require "minitest/mock"

class LettersControllerTest < ActionDispatch::IntegrationTest
  test "redirects unauthenticated user to login" do
    get letters_url

    assert_redirected_to login_url
  end
  test "saves and restores a draft without creating duplicates" do
    pet = create(:pet)
    sign_in(pet.user)

    assert_difference("Letter.count", 1) do
      patch draft_letters_url, params: { letter: { content: "書きかけの手紙" } }
    end
    assert_response :no_content
    draft = pet.letters.sole
    assert_equal "draft", draft.status
    assert_nil draft.sent_at

    assert_no_difference("Letter.count") do
      patch draft_letters_url, params: { letter: { content: "続きを書いた手紙" } }
    end
    get new_letter_url

    assert_response :success
    assert_select "textarea[name='letter[content]']", text: "続きを書いた手紙"
    assert_equal "続きを書いた手紙", draft.reload.content
  end

  test "confirms and edits the existing draft" do
    pet = create(:pet)
    draft = create(:letter, pet: pet)
    sign_in(pet.user)

    assert_no_difference("Letter.count") do
      post confirm_letters_url, params: { letter: { content: "確認する本文" } }
    end
    assert_redirected_to confirmation_letters_url
    get confirmation_letters_url
    assert_response :success
    assert_select ".letter-confirmation__letter", text: "確認する本文"

    post confirm_letters_url, params: { letter: { content: "修正した本文" } }
    assert_redirected_to confirmation_letters_url
    assert_equal "修正した本文", draft.reload.content
    assert_equal "draft", draft.status
    assert_nil draft.sent_at
  end

  test "rejects blank content at confirmation" do
    pet = create(:pet)
    sign_in(pet.user)

    assert_no_difference("Letter.count") do
      post confirm_letters_url, params: { letter: { content: " " } }
    end
    assert_response :unprocessable_entity
  end

  test "sends the draft and saves exactly one associated reply" do
    pet = create(:pet)
    draft = create(:letter, pet: pet)
    sign_in(pet.user)

    freeze_time do
      assert_no_difference("Letter.count") do
        assert_difference("Reply.count", 1) do
          post send_letter_letters_url
        end
      end
      assert_redirected_to delivery_letters_url
      assert_equal "sent", draft.reload.status
      assert_equal Time.current, draft.sent_at
      assert_equal draft.sent_at + Rails.application.config.x.reply_wait_time, draft.reply.available_at
      assert_equal ManagerReplyTemplate.render(pet: pet), draft.reply.content
    end

    assert_no_difference([ "Letter.count", "Reply.count" ]) do
      post send_letter_letters_url
    end
    assert_redirected_to new_letter_url
  end

  test "rolls back sending when the reply cannot be saved" do
    pet = create(:pet)
    draft = create(:letter, pet: pet)
    sign_in(pet.user)

    ManagerReplyTemplate.stub(:render, "") do
      assert_no_difference([ "Letter.count", "Reply.count" ]) do
        post send_letter_letters_url
      end
    end

    assert_response :unprocessable_entity
    assert_equal "draft", draft.reload.status
    assert_nil draft.sent_at
    assert_nil draft.reply
  end

  test "does not send a blank draft or create a reply" do
    pet = create(:pet)
    draft = create(:letter, pet: pet, content: "")
    sign_in(pet.user)

    assert_no_difference([ "Letter.count", "Reply.count" ]) do
      post send_letter_letters_url
    end

    assert_response :unprocessable_entity
    assert_equal "draft", draft.reload.status
    assert_nil draft.sent_at
  end

  test "only lists own sent letters and denies another users letter detail" do
    pet = create(:pet)
    own_letter = create(:letter, pet: pet, status: "sent", sent_at: Time.current)
    own_draft = create(:letter, pet: pet)
    other_letter = create(:letter, status: "sent", sent_at: Time.current, content: "他の人の本文")
    sign_in(pet.user)

    get letters_url
    assert_response :success
    assert_select "a[href='#{letter_path(own_letter)}']", count: 1
    assert_select "a[href='#{letter_path(own_draft)}']", count: 0
    assert_select "a[href='#{letter_path(other_letter)}']", count: 0

    get letter_url(own_letter)
    assert_response :success
    get letter_url(other_letter)
    assert_redirected_to letters_url
    assert_not_includes response.body, other_letter.content
    get letter_url(own_draft)
    assert_redirected_to letters_url
  end

  test "draft parameters cannot change ownership or mark a letter as sent" do
    pet = create(:pet)
    other_draft = create(:letter)
    sign_in(pet.user)

    patch draft_letters_url, params: {
      id: other_draft.id,
      letter: { content: "自分の本文", pet_id: other_draft.pet_id, status: "sent", sent_at: Time.current }
    }

    assert_response :no_content
    draft = pet.letters.sole
    assert_equal "自分の本文", draft.content
    assert_equal "draft", draft.status
    assert_nil draft.sent_at
    assert_equal "こむぎへの手紙", other_draft.reload.content
    assert_equal "draft", other_draft.status
  end

  test "cannot send another users draft by specifying its id" do
    pet = create(:pet)
    other_draft = create(:letter)
    sign_in(pet.user)

    assert_no_difference([ "Letter.count", "Reply.count" ]) do
      post send_letter_letters_url, params: { id: other_draft.id }
    end

    assert_redirected_to new_letter_url
    assert_equal "draft", other_draft.reload.status
    assert_nil other_draft.sent_at
  end

  test "rolls back sending when the reply availability is missing" do
    pet = create(:pet)
    draft = create(:letter, pet: pet)
    sign_in(pet.user)
    # Reject the availability on the actual Reply validation path.
    validator = lambda do |reply|
      reply.available_at = nil
    end
    Reply.set_callback(:validation, :before, validator)
    begin
      assert_no_difference([ "Letter.count", "Reply.count" ]) { post send_letter_letters_url }
      assert_response :unprocessable_entity
      assert_equal "draft", draft.reload.status
      assert_nil draft.sent_at
      assert_nil draft.reply
    ensure
      Reply.skip_callback(:validation, :before, validator)
    end
  end

  private

  def sign_in(user)
    post login_url, params: { email: user.email, password: "password" }
    assert_redirected_to root_url
  end
end
