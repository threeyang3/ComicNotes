// A commit can precede DOMContentLoaded. Some sites publish chapter links
// or page images in a later task. Observe a short burst in the same bridge
// call, then let the reader's bounded polling handle slower pages.
String websiteContentProbe(String script, {int observeMilliseconds = 1500}) =>
    '''
      if (document.readyState === 'loading') {
        await new Promise(resolve => {
          const done = () => {
            clearTimeout(timer);
            document.removeEventListener('DOMContentLoaded', done);
            document.removeEventListener('readystatechange', parsed);
            resolve();
          };
          // The parser finishes before deferred scripts and DOMContentLoaded.
          // A static catalog is usable as soon as the DOM is interactive.
          const parsed = () => {
            if (document.readyState !== 'loading') done();
          };
          const timer = setTimeout(done, 1500);
          document.addEventListener('readystatechange', parsed);
          document.addEventListener('DOMContentLoaded', done, {once:true});
        });
      }
      const read = () => (
        $script
      );
      const first = read();
      if (first != null || typeof MutationObserver === 'undefined') return first;
      return await new Promise(resolve => {
        let pending, deadline;
        const finish = value => {
          observer.disconnect();
          clearTimeout(pending);
          clearTimeout(deadline);
          resolve(value);
        };
        const check = finalAttempt => {
          pending = undefined;
          try {
            const value = read();
            if (value != null || finalAttempt) finish(value);
          } catch (_) {
            finish(null);
          }
        };
        const observer = new MutationObserver(() => {
          if (pending == null) pending = setTimeout(() => check(false), 24);
        });
        observer.observe(document, {
          subtree: true, childList: true, characterData: true,
          attributes: true, attributeFilter: ['src', 'data-src', 'href']
        });
        deadline = setTimeout(() => {
          clearTimeout(pending);
          check(true);
        }, $observeMilliseconds);
      });
    ''';
