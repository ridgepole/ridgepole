# frozen_string_literal: true

describe 'Ridgepole::Client#diff -> migrate', condition: :mysql80 do
  let(:actual_dsl) do
    <<-RUBY
      create_table "employees", force: :cascade do |t|
        t.string "first_name", limit: 14
        t.string "last_name", limit: 16
        t.index ["first_name", "last_name"], name: "idx", #{index_options}
      end
    RUBY
  end

  before { subject.diff(actual_dsl).migrate }
  subject { client }

  {
    'order: :desc' => 'order: :desc',
    'order: { first_name: :desc }' => 'order: { first_name2: :desc }',
    'order: { last_name: :desc }' => 'order: { last_name: :desc }',
    'length: 5' => 'length: 5',
    'length: { first_name: 5 }' => 'length: { first_name2: 5 }',
  }.each do |actual_options, expected_options|
    context "when rename column (#{actual_options})" do
      let(:index_options) { actual_options }

      let(:expected_dsl) do
        <<-RUBY
          create_table "employees", force: :cascade do |t|
            t.string "first_name2", limit: 14, renamed_from: "first_name"
            t.string "last_name", limit: 16
            t.index ["first_name2", "last_name"], name: "idx", #{expected_options}
          end
        RUBY
      end

      it {
        delta = subject.diff(expected_dsl)
        expect(delta.script).to match_fuzzy 'rename_column("employees", "first_name", "first_name2")'
        delta.migrate
        expect(subject.diff(expected_dsl).differ?).to be_falsy
      }
    end
  end

  {
    'order: :desc' => 'order: :desc',
    'order: { first_name: :desc }' => 'order: { first_name: :desc }',
    'order: { last_name: :desc }' => nil,
    'length: 5' => 'length: 5',
    'length: { last_name: 5 }' => nil,
  }.each do |actual_options, expected_options|
    context "when drop column (#{actual_options})" do
      let(:index_options) { actual_options }

      let(:expected_dsl) do
        <<-RUBY
          create_table "employees", force: :cascade do |t|
            t.string "first_name", limit: 14
            t.index #{['["first_name"]', 'name: "idx"', expected_options].compact.join(', ')}
          end
        RUBY
      end

      it {
        delta = subject.diff(expected_dsl)
        expect(delta.script).to match_fuzzy 'remove_column("employees", "last_name")'
        delta.migrate
        expect(subject.diff(expected_dsl).differ?).to be_falsy
      }
    end
  end
end
