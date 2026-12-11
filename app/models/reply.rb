class Reply < ApplicationRecord
  belongs_to :letter

  validates :content, :available_at, presence: true
end
