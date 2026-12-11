require "test_helper"

class RepliesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @pet = create(:pet)
    @letter = create(:letter, pet: @pet, status: "sent", sent_at: Time.current.change(usec: 0))
    @reply = create(:reply, letter: @letter)
  end

  test "redirects an unauthenticated user without marking the reply as read" do
    get reply_url(@reply)

    assert_redirected_to login_url
    assert_nil @reply.reload.read_at
  end

  test "cannot view a reply one second before it becomes available" do
    sign_in(@pet.user)

    travel_to @letter.reply_available_at - 1.second do
      get reply_url(@reply)

      assert_redirected_to root_url
      assert_equal "お返事はまだ届いていません", flash[:alert]
      assert_nil @reply.reload.read_at
      assert_not_includes response.body, @reply.content
    end
  end

  test "can view a reply at its availability time and marks it as read" do
    sign_in(@pet.user)
    assert_nil @reply.read_at

    travel_to @letter.reply_available_at do
      get reply_url(@reply)

      assert_response :success
      assert_select ".reply-letter__body", text: @reply.content
      assert_equal Time.current, @reply.reload.read_at
    end
  end

  test "can reread an available reply without changing its first read time" do
    sign_in(@pet.user)
    first_read_at = @letter.reply_available_at + 1.second

    travel_to first_read_at do
      get reply_url(@reply)
      assert_response :success
      assert_equal first_read_at, @reply.reload.read_at
    end

    travel_to first_read_at + 1.minute do
      get reply_url(@reply)

      assert_response :success
      assert_equal first_read_at, @reply.reload.read_at
    end
  end

  test "cannot view another users reply or mark it as read" do
    sign_in(create(:user))

    travel_to @letter.reply_available_at + 1.second do
      get reply_url(@reply)

      assert_redirected_to root_url
      assert_equal "お返事が見つかりません", flash[:alert]
      assert_nil @reply.reload.read_at
      assert_not_includes response.body, @reply.content
      get root_url
      assert_select "a[href='#{reply_path(@reply)}']", count: 0
    end
  end

  test "links an available reply to its corresponding sent letter" do
    sign_in(@pet.user)

    travel_to @letter.reply_available_at + 1.second do
      get reply_url(@reply)

      assert_response :success
      assert_select "a[href='#{letter_path(@letter)}']", text: "この返事に対応する手紙を読む"
      get letter_url(@letter)
      assert_response :success
      assert_select ".sent-letter__body", text: @letter.content
    end
  end

  test "shows arrival and unread indicators only after availability until read" do
    sign_in(@pet.user)

    travel_to @letter.reply_available_at - 1.second do
      get root_url
      assert_select ".top-page__reply-notice", count: 0
      get letters_url
      assert_select "a[href='#{reply_path(@reply)}']", count: 0
      get letter_url(@letter)
      assert_select ".sent-letter__waiting", count: 1
    end

    travel_to @letter.reply_available_at + 1.second do
      get root_url
      assert_select ".top-page__reply-notice[href='#{reply_path(@reply)}']", count: 1
      get letters_url
      assert_select "a[href='#{reply_path(@reply)}'] .letter-list__item-status", text: "未読"
      assert_nil @reply.reload.read_at
      get letter_url(@letter)
      assert_select "a[href='#{reply_path(@reply)}']", count: 1

      get reply_url(@reply)
      assert_response :success
      get root_url
      assert_select ".top-page__reply-notice", count: 0
      get letters_url
      assert_select "a[href='#{reply_path(@reply)}']", count: 1
      assert_select ".letter-list__item-status", count: 0
    end
  end

  test "all screens use the saved availability even after the wait setting changes" do
    sign_in(@pet.user)
    saved_available_at = @reply.available_at
    original_wait = Rails.application.config.x.reply_wait_time

    begin
      travel_to saved_available_at - 1.second do
        Rails.application.config.x.reply_wait_time = 0.seconds
        get root_url
        assert_select ".top-page__reply-notice", count: 0
        get letters_url
        assert_select "a[href='#{reply_path(@reply)}']", count: 0
        get letter_url(@letter)
        assert_select ".sent-letter__waiting", count: 1
        get reply_url(@reply)
        assert_redirected_to root_url
        assert_nil @reply.reload.read_at
      end

      travel_to saved_available_at do
        Rails.application.config.x.reply_wait_time = 1.day
        get root_url
        assert_select ".top-page__reply-notice[href='#{reply_path(@reply)}']", count: 1
        get letters_url
        assert_select "a[href='#{reply_path(@reply)}']", count: 1
        get letter_url(@letter)
        assert_select "a[href='#{reply_path(@reply)}']", count: 1
        get reply_url(@reply)
        assert_response :success
        assert_equal Time.current, @reply.reload.read_at
        assert_equal saved_available_at, @reply.available_at
      end
    ensure
      Rails.application.config.x.reply_wait_time = original_wait
    end
  end

  private

  def sign_in(user)
    post login_url, params: { email: user.email, password: "password" }
    assert_redirected_to root_url
  end
end
