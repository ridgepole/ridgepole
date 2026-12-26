# frozen_string_literal: true

describe 'Ridgepole::Client#diff -> migrate' do
  let(:actual_dsl) do
    <<-RUBY
      create_table "employees", force: :cascade do |t|
        t.string "first_name", limit: 14, null: false, comment: "my comment"
        t.string "last_name", limit: 16, null: false, comment: "my comment"
      end
    RUBY
  end

  before { subject.diff(actual_dsl).migrate }
  subject { client(skip_column_comment_change: true) }

  context 'when change column ignore comment' do
    let(:dsl) do
      <<-RUBY
        create_table "employees", force: :cascade do |t|
          t.string "first_name", limit: 14, null: false
          t.string "last_name", limit: 16, null: false, comment: "my comment2"
        end
      RUBY
    end

    it { expect(subject.diff(dsl).differ?).to be_falsey }
  end

  context 'when change other options of columns' do
    let(:dsl) do
      <<-RUBY
        create_table "employees", force: :cascade do |t|
          t.string "first_name", limit: 20, null: false
          t.string "last_name", limit: 20, null: false, comment: "my comment2"
        end
      RUBY
    end

    let(:expected_dsl) do
      <<-RUBY
        create_table "employees", force: :cascade do |t|
          t.string "first_name", limit: 20, null: false, comment: "my comment"
          t.string "last_name", limit: 20, null: false, comment: "my comment"
        end
      RUBY
    end

    it {
      delta = subject.diff(dsl)
      expect(delta.differ?).to be_truthy
      delta.migrate
      expect(subject.dump).to match_ruby expected_dsl
      expect(subject.diff(dsl).differ?).to be_falsey
    }
  end
end
