# frozen_string_literal: true

describe 'Ridgepole::Client#diff -> migrate' do
  context 'when change only column null' do
    subject { client }

    let(:actual_dsl) do
      <<-RUBY
        create_table "users", force: :cascade do |t|
          t.bigint "account_id"
          t.string "name", limit: 255, default: "", null: false
          t.check_constraint "account_id IS NOT NULL", name: "chk_users_account_id_not_null"
        end
      RUBY
    end

    let(:expected_dsl) do
      <<-RUBY
        create_table "users", force: :cascade do |t|
          t.bigint "account_id", null: false
          t.string "name", limit: 255, default: ""
          t.check_constraint "account_id IS NOT NULL", name: "chk_users_account_id_not_null"
        end
      RUBY
    end

    before { subject.diff(actual_dsl).migrate }

    it {
      delta = subject.diff(expected_dsl)
      expect(delta.differ?).to be_truthy
      expect(subject.dump).to match_ruby actual_dsl
      expect(delta.script).to match_fuzzy <<-RUBY
        change_column_null("users", "account_id", false)
        change_column_null("users", "name", true)
      RUBY

      migrated, sql = delta.migrate(noop: true)
      expect(migrated).to be_truthy
      expect(sql).to match_fuzzy <<-SQL
        ALTER TABLE "users" ALTER COLUMN "account_id" SET NOT NULL
        ALTER TABLE "users" ALTER COLUMN "name" DROP NOT NULL
      SQL

      delta.migrate
      expect(subject.dump).to match_ruby expected_dsl
    }
  end

  context 'when change only column null (bulk change)' do
    subject { client(bulk_change: true) }

    let(:actual_dsl) do
      <<-RUBY
        create_table "users", force: :cascade do |t|
          t.bigint "account_id"
          t.string "name", limit: 255, default: "", null: false
          t.check_constraint "account_id IS NOT NULL", name: "chk_users_account_id_not_null"
        end
      RUBY
    end

    let(:expected_dsl) do
      <<-RUBY
        create_table "users", force: :cascade do |t|
          t.bigint "account_id", null: false
          t.string "name", limit: 255, default: ""
          t.check_constraint "account_id IS NOT NULL", name: "chk_users_account_id_not_null"
        end
      RUBY
    end

    before { client.diff(actual_dsl).migrate }

    it {
      delta = subject.diff(expected_dsl)
      expect(delta.differ?).to be_truthy
      expect(subject.dump).to match_ruby actual_dsl
      expect(delta.script).to match_fuzzy <<-RUBY
        change_table("users", bulk: true) do |t|
          t.change_null("account_id", false)
          t.change_null("name", true)
        end
      RUBY

      migrated, sql = delta.migrate(noop: true)
      expect(migrated).to be_truthy
      expect(sql).to match_fuzzy <<-SQL
        ALTER TABLE "users" ALTER COLUMN "account_id" SET NOT NULL, ALTER COLUMN "name" DROP NOT NULL
      SQL

      delta.migrate
      expect(subject.dump).to match_ruby expected_dsl
    }
  end

  context 'when change column null with other options' do
    subject { client }

    let(:actual_dsl) do
      <<-RUBY
        create_table "users", force: :cascade do |t|
          t.string "name", limit: 255
        end
      RUBY
    end

    let(:expected_dsl) do
      <<-RUBY
        create_table "users", force: :cascade do |t|
          t.string "name", limit: 255, default: "", null: false
        end
      RUBY
    end

    before { subject.diff(actual_dsl).migrate }

    it {
      delta = subject.diff(expected_dsl)
      expect(delta.differ?).to be_truthy
      expect(delta.script).to match_fuzzy <<-RUBY
        change_column("users", "name", :string, **#{{ limit: 255, default: '', null: false }})
      RUBY

      delta.migrate
      expect(subject.dump).to match_ruby expected_dsl
    }
  end

  context 'when delete null option of virtual column', condition: '>= 7.0' do
    subject { client }

    let(:actual_dsl) do
      <<-RUBY
        create_table "users", force: :cascade do |t|
          t.string "name"
          t.virtual "upper_name", type: :string, null: false, as: "upper((name)::text)", stored: true
        end
      RUBY
    end

    let(:expected_dsl) do
      <<-RUBY
        create_table "users", force: :cascade do |t|
          t.string "name"
          t.virtual "upper_name", type: :string, as: "upper((name)::text)", stored: true
        end
      RUBY
    end

    before { subject.diff(actual_dsl).migrate }

    it {
      delta = subject.diff(expected_dsl)
      expect(delta.differ?).to be_truthy
      delta.migrate
      expect(subject.dump).to match_ruby expected_dsl
    }
  end

  context 'when null: true is specified explicitly for virtual column', condition: '>= 7.0' do
    subject { client }

    let(:dsl) do
      <<-RUBY
        create_table "users", force: :cascade do |t|
          t.string "name"
          t.virtual "upper_name", type: :string, null: true, as: "upper((name)::text)", stored: true
        end
      RUBY
    end

    before { subject.diff(dsl).migrate }

    it { expect(subject.diff(dsl).differ?).to be_falsey }
  end
end
