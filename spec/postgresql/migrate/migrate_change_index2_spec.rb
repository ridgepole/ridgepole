# frozen_string_literal: true

describe 'Ridgepole::Client#diff -> migrate' do
  let(:dsl) do
    <<-RUBY
      create_table "employees", force: :cascade do |t|
        t.string "first_name", limit: 14
        t.string "last_name", limit: 16
        t.index #{index}
      end
    RUBY
  end

  before { subject.diff(dsl).migrate }
  subject { client }

  [
    '["first_name"], name: "idx", order: { first_name: :desc }',
    '["first_name"], name: "idx", order: { first_name: "DESC NULLS LAST" }',
    '["first_name", "last_name"], name: "idx", order: { first_name: :desc, last_name: :asc }',
    '["first_name"], name: "idx", opclass: :varchar_pattern_ops',
    '["first_name"], name: "idx", opclass: { first_name: :varchar_pattern_ops }',
    '["first_name", "last_name"], name: "idx", opclass: { first_name: :varchar_pattern_ops, last_name: :varchar_pattern_ops }',
    '["first_name", "last_name"], name: "idx", opclass: { last_name: :varchar_pattern_ops }'
  ].each do |definition|
    context "when index is not changed (#{definition})" do
      let(:index) { definition }

      it { expect(subject.diff(dsl).differ?).to be_falsy }
    end
  end

  context 'when opclass is changed' do
    let(:index) { '["first_name", "last_name"], name: "idx", opclass: { first_name: :varchar_pattern_ops }' }

    it {
      delta = subject.diff(dsl.sub('{ first_name: :varchar_pattern_ops }', '{ last_name: :varchar_pattern_ops }'))
      expect(delta.differ?).to be_truthy
      delta.migrate
      expect(subject.dump).to include 'opclass: { last_name: :varchar_pattern_ops }'
    }
  end
end
