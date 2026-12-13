class CreateTimeEntries < ActiveRecord::Migration[8.2]
  def change
    create_table :time_entries, id: :uuid, if_not_exists: true do |t|
      t.uuid :account_id, null: false
      t.uuid :card_id, null: false
      t.uuid :user_id, null: false
      t.datetime :started_at, null: false
      t.datetime :ended_at
      t.boolean :stopped, default: false, null: false
      t.boolean :auto_paused, default: false, null: false
      t.uuid :editor_id
      t.datetime :edited_at
      t.timestamps

      t.index [ :card_id, :user_id ]
      t.index [ :user_id, :ended_at ]
      t.index [ :account_id, :started_at ]
    end
  end
end
