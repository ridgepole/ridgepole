# frozen_string_literal: true

describe 'Ridgepole::Client#diff -> migrate' do
  context 'when change virtual column' do
    let(:actual_dsl) do
      <<-RUBY
        create_table "books", force: :cascade do |t|
          t.string   "title"
          t.virtual "title_length", type: :integer, null: false, as: "length(`title`)", stored: true
          t.virtual "upper_title", type: :string, null: false, as: "upper(`title`)"
          t.index ["title"], name: "index_books_on_title"
          t.index ["title_length"], name: "index_books_on_title_length"
        end
      RUBY
    end

    let(:expected_dsl) do
      <<-RUBY
        create_table "books", force: :cascade do |t|
          t.string   "title"
          t.virtual "title_length", type: :integer, null: false, as: "upper(`title`)", stored: true
          t.virtual "upper_title", type: :string, null: false, as: "length(`title`)"
          t.index ["title"], name: "index_books_on_title"
          t.index ["title_length"], name: "index_books_on_title_length"
        end
      RUBY
    end

    before { subject.diff(actual_dsl).migrate }
    subject { client }

    it {
      delta = subject.diff(expected_dsl)
      expect(delta.differ?).to be_truthy
      expect(subject.dump).to match_ruby actual_dsl
      delta.migrate
      expect(subject.dump).to match_ruby expected_dsl
    }
  end

  context 'when change virtual column without null option (issue #482) (no change)' do
    let(:actual_dsl) do
      <<-RUBY
        create_table "users", force: :cascade do |t|
          t.string "first_name", null: false
          t.virtual "full_name", type: :string, as: "concat(`last_name`,`first_name`)", stored: true
          t.string "last_name", null: false
          t.virtual "name_len", type: :integer, as: "length(`first_name`)", stored: true
          t.virtual "upper_name", type: :string, as: "upper(`last_name`)", stored: true
          t.string "zip_code"
        end
      RUBY
    end

    let(:expected_dsl) do
      <<-RUBY
        create_table "users", force: :cascade do |t|
          t.string "first_name", null: false
          t.virtual "full_name", type: :string, as: "concat(`first_name`,`last_name`)", stored: true
          t.string "last_name", null: false
          t.virtual "name_len", type: :integer, as: "length(`first_name`)", stored: true
          t.virtual "upper_name", type: :string, as: "upper(`last_name`)", stored: true
          t.string "zip_code"
        end
      RUBY
    end

    before { subject.diff(actual_dsl).migrate }
    subject { client }

    it {
      delta = subject.diff(expected_dsl)
      expect(delta.differ?).to be_truthy
      expect(subject.dump).to match_ruby actual_dsl
      delta.migrate
      expect(subject.dump).to match_ruby expected_dsl
    }
  end

  context 'when change virtual column without null option (issue #482)' do
    let(:actual_dsl) do
      <<-RUBY
        create_table "users", force: :cascade do |t|
          t.string "first_name", null: false
          t.virtual "full_name", type: :string, as: "concat(`last_name`,`first_name`)", stored: true
          t.string "last_name", null: false
          t.virtual "name_len", type: :integer, as: "length(`first_name`)"
          t.virtual "upper_name", type: :string, as: "upper(`last_name`)", stored: true
          t.string "zip_code"
        end
      RUBY
    end

    let(:expected_dsl) do
      <<-RUBY
        create_table "users", force: :cascade do |t|
          t.string "first_name", null: false
          t.virtual "full_name", type: :string, as: "concat(`last_name`,`first_name`)", stored: true
          t.string "last_name", null: false
          t.virtual "name_len", type: :integer, as: "length(`last_name`)"
          t.virtual "upper_name", type: :string, as: "upper(`first_name`)", stored: true
          t.string "zip_code", null: false
        end
      RUBY
    end

    before { subject.diff(actual_dsl).migrate }
    subject { client }

    it {
      delta = subject.diff(expected_dsl)
      expect(delta.differ?).to be_truthy
      expect(subject.dump).to match_ruby actual_dsl
      delta.migrate
      expect(subject.dump).to match_ruby expected_dsl
    }
  end

  context 'when change virtual column without null option (issue #482) (bulk mode)' do
    let(:actual_dsl) do
      <<-RUBY
        create_table "users", force: :cascade do |t|
          t.string "first_name", null: false
          t.virtual "full_name", type: :string, as: "concat(`last_name`,`first_name`)", stored: true
          t.string "last_name", null: false
          t.virtual "name_len", type: :integer, as: "length(`first_name`)"
          t.virtual "upper_name", type: :string, as: "upper(`last_name`)", stored: true
          t.string "zip_code"
        end
      RUBY
    end

    let(:expected_dsl) do
      <<-RUBY
        create_table "users", force: :cascade do |t|
          t.string "first_name", null: false
          t.virtual "full_name", type: :string, as: "concat(`last_name`,`first_name`)", stored: true
          t.string "last_name", null: false
          t.virtual "name_len", type: :integer, as: "length(`last_name`)"
          t.virtual "upper_name", type: :string, as: "upper(`first_name`)", stored: true
          t.string "zip_code", null: false
        end
      RUBY
    end

    before { subject.diff(actual_dsl).migrate }
    subject { client(bulk_change: true) }

    it {
      delta = subject.diff(expected_dsl)
      expect(delta.differ?).to be_truthy
      expect(subject.dump).to match_ruby actual_dsl
      delta.migrate
      expect(subject.dump).to match_ruby expected_dsl
    }
  end

  context 'when delete null option of virtual column' do
    let(:actual_dsl) do
      <<-RUBY
        create_table "books", force: :cascade do |t|
          t.string   "title"
          t.virtual "title_length", type: :integer, null: false, as: "length(`title`)", stored: true
          t.virtual "upper_title", type: :string, null: false, as: "upper(`title`)"
        end
      RUBY
    end

    let(:expected_dsl) do
      <<-RUBY
        create_table "books", force: :cascade do |t|
          t.string   "title"
          t.virtual "title_length", type: :integer, as: "length(`title`)", stored: true
          t.virtual "upper_title", type: :string, as: "upper(`title`)"
        end
      RUBY
    end

    before { subject.diff(actual_dsl).migrate }
    subject { client }

    it {
      delta = subject.diff(expected_dsl)
      expect(delta.differ?).to be_truthy
      expect(subject.dump).to match_ruby actual_dsl
      delta.migrate
      expect(subject.dump).to match_ruby expected_dsl
    }
  end

  [false, true].each do |bulk_change|
    context "when change nullability of virtual column (bulk_change: #{bulk_change})" do
      let(:actual_dsl) do
        <<-RUBY
          create_table "books", force: :cascade do |t|
            t.string   "title"
            t.virtual "lower_title", type: :string, null: false, as: "lower(`title`)", stored: true
            t.virtual "title_length", type: :integer, null: false, comment: "DEFAULT NULL", as: "length(`title`)", stored: true
            t.virtual "upper_title", type: :string, null: false, comment: "DEFAULT NULL", as: "upper(`title`)"
          end
        RUBY
      end

      let(:expected_dsl) do
        <<-RUBY
          create_table "books", force: :cascade do |t|
            t.string   "title"
            t.virtual "lower_title", type: :string, as: "lower(`title`)", stored: true
            t.virtual "title_length", type: :integer, comment: "DEFAULT NULL", as: "length(`title`)", stored: true
            t.virtual "upper_title", type: :string, comment: "DEFAULT NULL", as: "upper(`title`)"
          end
        RUBY
      end

      before { client.diff(actual_dsl).migrate }
      subject { client(bulk_change: bulk_change) }

      it 'drops NOT NULL' do
        delta = subject.diff(expected_dsl)
        expect(delta.differ?).to be_truthy
        delta.migrate
        expect(subject.dump).to match_ruby expected_dsl
        expect(subject.diff(expected_dsl).differ?).to be_falsey
      end

      it 'drops NOT NULL and changes the expression' do
        dsl = expected_dsl.sub('length(`title`)', 'char_length(`title`)').sub('upper(`title`)', 'reverse(`title`)')
        subject.diff(dsl).migrate
        expect(subject.dump).to match_ruby dsl
      end

      it 'changes the expression of a nullable column' do
        subject.diff(expected_dsl).migrate
        dsl = expected_dsl.sub('length(`title`)', 'char_length(`title`)').sub('upper(`title`)', 'reverse(`title`)')
        subject.diff(dsl).migrate
        expect(subject.dump).to match_ruby dsl
      end

      it 'keeps DEFAULT NULL of a normal column changed together' do
        dsl = expected_dsl.sub('t.string   "title"', 't.string   "title", limit: 100')
        delta = subject.diff(dsl)
        _, sql = delta.migrate(noop: true)
        expect(sql).to include('`title` varchar(100) DEFAULT NULL')
        delta.migrate
        expect(subject.dump).to match_ruby dsl
      end
    end
  end

  # NOTE: MySQL 5.7 always makes generated timestamp columns NOT NULL if explicit_defaults_for_timestamp is off.
  { 1 => %i[mysql57 mysql80], 0 => :mysql80 }.each do |explicit_defaults, cond|
    context "when change virtual timestamp column (explicit_defaults_for_timestamp: #{explicit_defaults})", condition: cond do
      let(:actual_dsl) do
        <<-RUBY
          create_table "books", force: :cascade do |t|
            t.timestamp "published_at"
            t.virtual "expires_at", type: :timestamp, null: false, as: "`published_at`", stored: true
          end
        RUBY
      end

      let(:expected_dsl) { actual_dsl.sub('null: false, ', '') }

      before { subject.diff(actual_dsl).migrate }
      subject { client({}, { variables: { explicit_defaults_for_timestamp: explicit_defaults } }) }

      it {
        delta = subject.diff(expected_dsl)
        expect(delta.differ?).to be_truthy
        delta.migrate
        expect(subject.diff(expected_dsl).differ?).to be_falsey
      }
    end
  end

  context 'when null: true is specified explicitly for virtual column' do
    let(:dsl) do
      <<-RUBY
        create_table "books", force: :cascade do |t|
          t.string   "title"
          t.virtual "upper_title", type: :string, null: true, as: "upper(`title`)", stored: true
        end
      RUBY
    end

    before { subject.diff(dsl).migrate }
    subject { client }

    it { expect(subject.diff(dsl).differ?).to be_falsey }
  end
end
