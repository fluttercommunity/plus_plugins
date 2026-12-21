// Copyright 2019 The Chromium Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package dev.fluttercommunity.plus.connectivity;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import androidx.annotation.RequiresApi;
import androidx.core.content.ContextCompat;
import io.flutter.plugin.common.EventChannel;
import java.util.List;

/**
 * The ConnectivityBroadcastReceiver receives the connectivity updates and send them to the UIThread
 * through an {@link EventChannel.EventSink}
 *
 * <p>Use {@link
 * io.flutter.plugin.common.EventChannel#setStreamHandler(io.flutter.plugin.common.EventChannel.StreamHandler)}
 * to set up the receiver.
 */
public class ConnectivityBroadcastReceiver extends BroadcastReceiver
    implements EventChannel.StreamHandler {
  private final Context context;
  private final Connectivity connectivity;
  private EventChannel.EventSink events;
  private final Handler mainHandler = new Handler(Looper.getMainLooper());
  private ConnectivityManager.NetworkCallback networkCallback;
  public static final String CONNECTIVITY_ACTION = "android.net.conn.CONNECTIVITY_CHANGE";

  public ConnectivityBroadcastReceiver(Context context, Connectivity connectivity) {
    this.context = context;
    this.connectivity = connectivity;
  }

  @Override
  public void onListen(Object arguments, EventChannel.EventSink events) {
    this.events = events;
    if (android.os.Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
      networkCallback =
          new ConnectivityManager.NetworkCallback() {
            @Override
            public void onAvailable(Network network) {
              // onAvailable is called when the phone switches to a new network
              // e.g. the phone was offline and gets wifi connection
              // or the phone was on wifi and now switches to mobile.
              // The plugin sends the current capability connection to the users.
              sendEvent(connectivity.getCapabilitiesFromNetwork(network));
            }

            @Override
            public void onCapabilitiesChanged(
                Network network, NetworkCapabilities networkCapabilities) {
              // This callback is called multiple times after a call to onAvailable
              // this also causes multiple callbacks to the Flutter layer.
              sendEvent(connectivity.getCapabilitiesList(networkCapabilities));
            }

            @Override
            public void onLost(Network network) {
              // This callback is called when a capability is lost.
              //
              // The provided Network object contains information about the
              // network capability that has been lost, so we cannot use it.
              //
              // Instead, post the current network but with a delay long enough
              // that we avoid a race condition.
              sendCurrentStatusWithDelay();
            }

            @RequiresApi(api = Build.VERSION_CODES.Q)
            @Override
            public void onBlockedStatusChanged(Network network, boolean blocked) {
              // This callback is called when the app's access to the default network
              // is blocked or unblocked without the network itself changing,
              // e.g. Android blocks the network of an app in the background
              // (battery saver, app standby, background restrictions).
              //
              // While the app is blocked, getActiveNetwork() returns null, so an
              // onLost in that state reports "none". When the app gets unblocked
              // no onAvailable follows, so the plugin sends the network state here.
              if (!blocked) {
                sendEvent(connectivity.getCapabilitiesFromNetwork(network));
              }
            }
          };
      connectivity.getConnectivityManager().registerDefaultNetworkCallback(networkCallback);
    } else {
      ContextCompat.registerReceiver(
          context,
          this,
          new IntentFilter(CONNECTIVITY_ACTION),
          ContextCompat.RECEIVER_NOT_EXPORTED);
    }
    // Need to emit first event with connectivity types without waiting for first change in system
    // that might happen much later
    sendEvent(connectivity.getNetworkTypes());
  }

  @Override
  public void onCancel(Object arguments) {
    if (android.os.Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
      safelyUnregisterNetworkCallback();
    } else {
      safelyUnregisterReceiver();
    }
  }

  @RequiresApi(api = Build.VERSION_CODES.LOLLIPOP)
  void safelyUnregisterNetworkCallback() {
    if (networkCallback != null) {
      try {
        connectivity.getConnectivityManager().unregisterNetworkCallback(networkCallback);
      } catch (Exception e) {
        // ignore the error
      } finally {
        networkCallback = null;
      }
    }
  }

  void safelyUnregisterReceiver() {
    try {
      context.unregisterReceiver(this);
    } catch (Exception e) {
      // listen never called, ignore the error
    }
  }

  @Override
  public void onReceive(Context context, Intent intent) {
    if (events != null) {
      events.success(connectivity.getNetworkTypes());
    }
  }

  private void sendEvent(List<String> networkTypes) {
    Runnable runnable = () -> events.success(networkTypes);
    // Emit events on main thread
    mainHandler.post(runnable);
  }

  private void sendCurrentStatusWithDelay() {
    Runnable runnable = () -> events.success(connectivity.getNetworkTypes());
    // Emit events on main thread
    // 500 milliseconds to avoid race conditions
    mainHandler.postDelayed(runnable, 500);
  }
}
