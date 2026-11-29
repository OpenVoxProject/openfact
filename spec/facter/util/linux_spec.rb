# frozen_string_literal: true

describe Facter::Util::Linux do
  describe '#process_running?' do
    let(:pidfile_glob) { '{/run,/var/run}/dhcpcd{,*,/}*.pid' }
    let(:proc_glob) { '/proc/[0-9]*/comm' }
    let(:pidfiles) { [] }
    let(:proc_comms) { [] }

    before do
      allow(Dir).to receive(:glob).with(pidfile_glob).and_return(pidfiles)
      allow(Dir).to receive(:glob).with(proc_glob).and_return(proc_comms)
      allow(Dir).to receive(:exist?).with('/proc').and_return(true)
    end

    context 'when scanning /proc' do
      let(:proc_comms) { ['/proc/100/comm', '/proc/200/comm', '/proc/300/comm'] }

      before do
        allow(Facter::Util::FileHelper).to receive(:safe_read).with('/proc/300/comm', nil).and_return("dhcpcd\n")
      end

      [Errno::ESRCH, Errno::ENOENT].each do |error|
        context "when a process exits and reading its comm raises #{error}" do
          before do
            allow(Facter::Util::FileHelper).to receive(:safe_read).with('/proc/100/comm', nil).and_raise(error)
            allow(Facter::Util::FileHelper).to receive(:safe_read).with('/proc/200/comm', nil).and_return("bash\n")
          end

          it 'keeps looking and finds the process' do
            expect(Facter::Util::Linux.process_running?('dhcpcd')).to be(true)
          end
        end
      end

      context 'when every candidate process has exited' do
        let(:proc_comms) { ['/proc/100/comm', '/proc/200/comm'] }

        before do
          allow(Facter::Util::FileHelper).to receive(:safe_read).with('/proc/100/comm', nil).and_raise(Errno::ESRCH)
          allow(Facter::Util::FileHelper).to receive(:safe_read).with('/proc/200/comm', nil).and_raise(Errno::ENOENT)
        end

        it 'returns false' do
          expect(Facter::Util::Linux.process_running?('dhcpcd')).to be(false)
        end
      end
    end

    context 'when reading a /proc file fails for another reason' do
      let(:proc_comms) { ['/proc/100/comm'] }

      before do
        allow(Facter::Util::FileHelper).to receive(:safe_read).with('/proc/100/comm', nil).and_raise(Errno::EIO)
      end

      it 'lets the error propagate' do
        expect { Facter::Util::Linux.process_running?('dhcpcd') }.to raise_error(Errno::EIO)
      end
    end

    context 'when a pidfile names a process that exits before it is inspected' do
      let(:pidfiles) { ['/run/dhcpcd/dhcpcd.pid'] }

      before do
        allow(File).to receive(:file?).with('/run/dhcpcd/dhcpcd.pid').and_return(true)
        allow(Facter::Util::FileHelper).to receive(:safe_read).with('/run/dhcpcd/dhcpcd.pid', '').and_return("4242\n")
        allow(Process).to receive(:kill).with(0, 4242).and_return(1)
        allow(Facter::Util::FileHelper).to receive(:safe_read).with('/proc/4242/comm', nil).and_raise(Errno::ENOENT)
        allow(Facter::Util::FileHelper).to receive(:safe_read).with('/proc/4242/cmdline', nil).and_raise(Errno::ENOENT)
      end

      it 'returns false instead of raising' do
        expect(Facter::Util::Linux.process_running?('dhcpcd')).to be(false)
      end
    end
  end
end
