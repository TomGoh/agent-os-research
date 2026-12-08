/* SPDX-License-Identifier: Apache-2.0 */

package com.kylinos.agentos;

import android.content.Context;
import android.net.Uri;
import android.webkit.CookieManager;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

import java.io.ByteArrayInputStream;
import java.util.Collections;
import java.util.function.Consumer;

final class DshWebView extends WebView {
    private static final String AUTHORITY = "127.0.0.1:13080";

    DshWebView(Context context, Consumer<DshWebView> onReady, Consumer<DshWebView> onError) {
        super(context);
        WebSettings settings = getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setJavaScriptCanOpenWindowsAutomatically(false);
        settings.setSupportMultipleWindows(false);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        CookieManager.getInstance().setAcceptThirdPartyCookies(this, false);

        setWebViewClient(new WebViewClient() {
            private boolean firstPage = true;

            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                return !sameOrigin(request.getUrl());
            }

            @Override
            public WebResourceResponse shouldInterceptRequest(WebView view,
                    WebResourceRequest request) {
                if (sameOrigin(request.getUrl())) {
                    return null;
                }
                return new WebResourceResponse("text/plain", "UTF-8", 403, "Forbidden",
                        Collections.emptyMap(), new ByteArrayInputStream(new byte[0]));
            }

            @Override
            public void onPageFinished(WebView view, String url) {
                Uri uri = Uri.parse(url);
                if (firstPage && sameOrigin(uri) && uri.getQueryParameter("token") == null) {
                    firstPage = false;
                    // The startup link has done its job. Keep it out of the back stack.
                    view.clearHistory();
                    onReady.accept(DshWebView.this);
                }
            }

            @Override
            public void onReceivedError(WebView view, WebResourceRequest request,
                    WebResourceError error) {
                if (request.isForMainFrame()) {
                    onError.accept(DshWebView.this);
                }
            }

            @Override
            public void onReceivedHttpError(WebView view, WebResourceRequest request,
                    WebResourceResponse response) {
                if (request.isForMainFrame()) {
                    onError.accept(DshWebView.this);
                }
            }

            @Override
            public boolean onRenderProcessGone(WebView view, RenderProcessGoneDetail detail) {
                onError.accept(DshWebView.this);
                return true;
            }
        });
    }

    static boolean isEntry(String url) {
        if (url == null || url.isEmpty() || url.length() > 2048) {
            return false;
        }
        Uri uri = Uri.parse(url);
        if (!sameOrigin(uri) || uri.getFragment() != null) {
            return false;
        }
        String path = uri.getEncodedPath();
        return path == null || path.isEmpty() || "/".equals(path);
    }

    private static boolean sameOrigin(Uri uri) {
        return "http".equals(uri.getScheme()) && AUTHORITY.equals(uri.getEncodedAuthority());
    }
}
