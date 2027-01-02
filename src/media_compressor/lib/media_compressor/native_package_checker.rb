# frozen_string_literal: true

require_relative 'fiddle_loader'

module MediaCompressor
  # Queries macOS NSWorkspace in-process for package directories.
  class NativePackageChecker
    FRAMEWORK = '/System/Library/Frameworks/AppKit.framework/AppKit'
    OBJC = '/usr/lib/libobjc.A.dylib'

    def initialize
      @mutex = Mutex.new
      @initialization_error = nil
      @ready = load_library
    end

    def ready?
      @ready
    end

    def ensure_ready!
      return if @ready

      raise CommandError, "Native package detection failed to initialize: #{@initialization_error || 'unknown error'}"
    end

    def package?(path)
      return nil unless @ready

      @mutex.synchronize { query(path) }
    rescue StandardError
      nil
    end

    private

    def load_library
      FiddleLoader.require_fiddle
      @handles = [Fiddle.dlopen(FRAMEWORK), Fiddle.dlopen(OBJC)]
      objc = @handles.last
      @get_class = function(objc['objc_getClass'], [Fiddle::TYPE_VOIDP], Fiddle::TYPE_VOIDP)
      @selector = function(objc['sel_registerName'], [Fiddle::TYPE_VOIDP], Fiddle::TYPE_VOIDP)
      @msg_pointer = function(objc['objc_msgSend'], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP], Fiddle::TYPE_VOIDP)
      @msg_pointer_arg = function(
        objc['objc_msgSend'], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP], Fiddle::TYPE_VOIDP
      )
      @msg_bool_arg = function(
        objc['objc_msgSend'], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP], Fiddle::TYPE_CHAR
      )
      @msg_void = function(objc['objc_msgSend'], [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP], Fiddle::TYPE_VOID)
      @nsstring = @get_class.call(cstr('NSString'))
      @alloc_selector = selector('alloc')
      @init_selector = selector('initWithUTF8String:')
      @release_selector = selector('release')
      @is_package_selector = selector('isFilePackageAtPath:')
      @workspace = @msg_pointer.call(@get_class.call(cstr('NSWorkspace')), selector('sharedWorkspace'))
      ready = !@nsstring.null? && !@workspace.null?
      @initialization_error = 'AppKit or Objective-C runtime unavailable' unless ready
      ready
    rescue Fiddle::DLError, LoadError, StandardError => e
      @initialization_error = e.message
      false
    end

    def function(pointer, arguments, return_type)
      Fiddle::Function.new(pointer, arguments, return_type)
    end

    def selector(name)
      @selector.call(cstr(name))
    end

    def cstr(text)
      Fiddle::Pointer["#{text}\0"]
    end

    def query(path)
      string = @msg_pointer_arg.call(
        @msg_pointer.call(@nsstring, @alloc_selector),
        @init_selector, cstr(path)
      )
      return nil if string.null?

      begin
        @msg_bool_arg.call(@workspace, @is_package_selector, string) != 0
      ensure
        @msg_void.call(string, @release_selector)
      end
    end
  end
end
