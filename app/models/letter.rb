class Letter < ApplicationRecord
  belongs_to :pet
  has_one :reply, dependent: :destroy

  scope :with_available_reply, lambda {
    joins(:reply)
      .where(replies: { available_at: ..Time.current })
  }

  validates :content, presence: true, on: :confirmation

  def reply_available_at
    reply&.available_at
  end

  def reply_available?
    return false unless reply_available_at

    Time.current >= reply_available_at
  end
end
