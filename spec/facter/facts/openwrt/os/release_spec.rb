# frozen_string_literal: true

describe Facts::Openwrt::Os::Release do
  describe '#call_the_resolver' do
    subject(:fact) { Facts::Openwrt::Os::Release.new }

    before do
      allow(Facter::Resolvers::SpecificReleaseFile).to receive(:resolve)
        .with(:release, { release_file: '/etc/openwrt_version',
                          regex: /^(\d+\.\d+.*)/ })
        .and_return(value)
    end

    context 'when version is retrieved from specific file' do
      let(:value) { /^(\d+\.\d+.*)/.match('19.4') }
      let(:release) { { 'full' => '19.4', 'major' => '19', 'minor' => '4' } }

      it 'returns operating system name fact' do
        expect(fact.call_the_resolver).to be_an_instance_of(Array).and \
          contain_exactly(an_object_having_attributes(name: 'os.release', value: release),
                          an_object_having_attributes(name: 'operatingsystemmajrelease',
                                                      value: release['major'], type: :legacy),
                          an_object_having_attributes(name: 'operatingsystemrelease',
                                                      value: release['full'], type: :legacy))
      end
    end

    context 'when version is retrieved from os-release file' do
      let(:value) { nil }
      let(:os_release) { '19.4' }
      let(:release) { { 'full' => '19.4', 'major' => '19', 'minor' => '4' } }

      before do
        allow(Facter::Resolvers::OsRelease).to receive(:resolve).with(:version_id).and_return(os_release)
      end

      it 'returns operating system name fact' do
        expect(fact.call_the_resolver).to be_an_instance_of(Array).and \
          contain_exactly(an_object_having_attributes(name: 'os.release', value: release),
                          an_object_having_attributes(name: 'operatingsystemmajrelease',
                                                      value: release['major'], type: :legacy),
                          an_object_having_attributes(name: 'operatingsystemrelease',
                                                      value: release['full'], type: :legacy))
      end

      context 'when release can\'t be received' do
        let(:os_release) { nil }

        it 'returns operating system name fact' do
          expect(fact.call_the_resolver).to be_an_instance_of(Facter::ResolvedFact).and \
            have_attributes(name: 'os.release', value: nil)
        end
      end
    end
  end

  describe 'parsing /etc/openwrt_version' do
    subject(:release) { Facts::Openwrt::Os::Release.new.call_the_resolver.first.value }

    before do
      Facter::Resolvers::SpecificReleaseFile.invalidate_cache
      allow(Facter::Util::FileHelper).to receive(:safe_read).with('/etc/openwrt_version', nil).and_return(content)
      allow(Facter::Resolvers::OsRelease).to receive(:resolve).with(:version_id).and_return('9.1.6')
    end

    after { Facter::Resolvers::SpecificReleaseFile.invalidate_cache }

    context 'when it contains a version' do
      let(:content) { "23.05.5\n" }

      it 'uses the version from the file' do
        expect(release).to eq('full' => '23.05.5', 'major' => '23', 'minor' => '05')
      end
    end

    context 'when it contains a commit hash starting with a digit' do
      let(:content) { "78e857ffe2ee5239e8bd23fcb153b7abf55ab676\n" }

      it 'falls back to VERSION_ID from os-release' do
        expect(release).to eq('full' => '9.1.6', 'major' => '9', 'minor' => '1')
      end
    end
  end
end
