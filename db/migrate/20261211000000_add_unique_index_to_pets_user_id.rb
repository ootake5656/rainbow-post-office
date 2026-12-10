class AddUniqueIndexToPetsUserId < ActiveRecord::Migration[7.2]
  def up
    duplicate = select_value(<<~SQL)
      SELECT 1 FROM pets GROUP BY user_id HAVING COUNT(*) > 1 LIMIT 1
    SQL
    if duplicate
      raise ActiveRecord::MigrationError, "Duplicate pets.user_id found; resolve duplicates before migrating"
    end

    remove_index :pets, :user_id
    add_index :pets, :user_id, unique: true
  end

  def down
    remove_index :pets, :user_id
    add_index :pets, :user_id
  end
end
