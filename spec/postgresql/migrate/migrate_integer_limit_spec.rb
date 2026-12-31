# frozen_string_literal: true

describe 'Ridgepole::Client#diff -> migrate' do
  context 'integer with limit' do
    let(:dsl) do
      erbh(<<-ERB)
        create_table "numbers", force: :cascade do |t|
          t.integer "limit1", limit: 1
          t.integer "limit2", limit: 2
          t.integer "limit3", limit: 3
          t.integer "limit4", limit: 4, default: 0, null: false
          t.integer "limit5", limit: 5
          t.integer "limit8", limit: 8, default: 0, null: false
          t.integer "limit8_array", limit: 8, array: true
        end
      ERB
    end

    before { subject.diff(dsl).migrate }
    subject { client }

    it {
      delta = subject.diff(dsl)
      expect(delta.differ?).to be_falsey
    }
  end

  context 'change the limit of integer columns' do
    let(:actual_dsl) do
      erbh(<<-ERB)
        create_table "numbers", force: :cascade do |t|
          t.integer "to_bigint"
          t.integer "to_integer", limit: 2
          t.integer "to_smallint"
        end
      ERB
    end

    let(:expected_dsl) do
      erbh(<<-ERB)
        create_table "numbers", force: :cascade do |t|
          t.integer "to_bigint", limit: 8
          t.integer "to_integer", limit: 4
          t.integer "to_smallint", limit: 2
        end
      ERB
    end

    before { subject.diff(actual_dsl).migrate }
    subject { client }

    it {
      delta = subject.diff(expected_dsl)
      expect(delta.differ?).to be_truthy
      delta.migrate
      expect(subject.dump).to match_ruby erbh(<<-ERB)
        create_table "numbers", force: :cascade do |t|
          t.bigint "to_bigint"
          t.integer "to_integer"
          t.integer "to_smallint", limit: 2
        end
      ERB
      expect(subject.diff(expected_dsl).differ?).to be_falsey
    }
  end
end
